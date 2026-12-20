---
status: accepted
date: 2026-11-12
decision-makers: [Emil]
consulted: [D-54, D-55, D-56, D-57, D-59, D-60, D-63, D-87, D-100, D-101, D-115, D-116, D-117, D-135, D-136, D-149, D-150, D-171, D-177, D-178, G-23, "docs/plans/a-database-outside-the-installation-as-a-resource.md"]
---

# D-170 · A PostgreSQL database outside the installation is a resource the chart lists, provisioned by a Job as a managing role that is no superuser, and reached only at the address ranges the chart names

*Amended by [D-201](0201-a-release-offers-a-database-outside-the-installation-once-its-check-has-passed-on-cloud-sql-and-the-run-on-rds-follows-without-holding-it.md) (accepted, 25 November 2026):* a release offers the feature once the check has passed on Cloud SQL; the run on RDS follows without holding it.

*Amended on 26 November 2026 ([#1820](https://github.com/EmpoweredHouse/eh-os/issues/1820)), as Emil
decided:* the chart writes `ehos-data`, its deny-everything rule and the operator's Role there
whatever it lists, also with no instance and no database outside the installation. An instance taken
out of the list keeps its `Cluster` and its sessions' roles, and the operator ends such a role
before its time only with that Role. The cost: an installation with no data has an empty namespace
and a Role that nothing uses. The test is `deploy/charts/ehos/tests/data_test.yaml`, "keeps the
namespace, its deny-everything rule and the operator's Role when no instance is listed".

*Note, 17 December 2026 ([#2651](https://github.com/EmpoweredHouse/eh-os/issues/2651)):* Postgrex
0.23.0 offers PostgreSQL 17's direct TLS (`ssl_negotiation: :direct`), and EHOS runs 0.23.1. The
sentence under "The application's proxy" that says it does not is out of date, and the first
trigger under "Revisit when" has fired. #2651 holds the revisit; until it is decided, the decision
holds.

*Note, 20 December 2026 ([#2651](https://github.com/EmpoweredHouse/eh-os/issues/2651)):* the
revisit is [D-253](0253-a-database-outside-the-installation-stays-reached-at-the-chart-s-address-ranges-after-postgrex-s-direct-tls-since-the-application-s-proxy-would-carry-it-only-at-a-cost-it-does-not-yet-repay.md) (accepted), which keeps
this record's address ranges: the application's proxy could carry a database only with a proxy of
each binding's own, sized for every query and kept across releases, and changes in every
application and in EHOS's own Jobs.

Amends: [D-54](0054-resources-bindings-and-a-schema-with-two-roles.md), whose
resources have a second provider; [D-55](0055-operator-realises-environments-and-deployments.md),
whose operator writes one more kind of Job and realises one more object;
[D-56](0056-what-a-workload-is-given-at-start.md) and
[D-59](0059-cert-manager-issues-and-trust-manager-copies-the-data-ca.md), whose workload is given
the CA of the database it is bound to;
[D-101](0101-a-teardown-deletes-cluster-objects-after-it-commits-keeps-a-schema-s-name-until-its-data-is-gone-and-the-operator-drops-only-what-is-plainly-ephemeral.md),
whose "only what is plainly ephemeral" is held, for these resources, by the Job's own code;
[D-136](0136-admission-holds-the-network-rules-the-operator-writes-in-an-environment-to-the-peers-ehos-names-and-runs-no-pod-there-without-its-deny-by-default.md),
whose "never an `ipBlock`" in an environment gains one exception;
[D-87](0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md) and
[D-116](0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md),
whose data sessions are for the instances EHOS runs;
[D-149](0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md),
whose connections kept for the applications, whose rule that production's data is reached only
from a role binding there, and whose end of every session before a deployment hold on those
instances alone; and
[D-171](0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md),
whose rule for a session on a database outside is not used, since no session is opened there.

## Context and problem statement

An application's database runs on a PostgreSQL instance that CloudNativePG runs inside the
installation, in `ehos-data` ([D-54](0054-resources-bindings-and-a-schema-with-two-roles.md)). The
register of resources knows one kind and one provider, and the architecture says so as a
shortfall: "a database the company already runs cannot be registered as a resource"
([resources, resource bindings and schemas](../architecture/operation/resources-and-schemas.md)),
and the seam for the databases applications get has never been swapped
([replaceable seams](../architecture/cross-cutting/replaceable-seams.md)). D-54 foresaw the second
provider: a resource records how it is provided, "later a client's own database".

Two things make it necessary now. The administrator of an installation may not want the
applications and their data on one server: a workload that leaves its pod is then on the machine
that holds every schema's files. And a managed database, Cloud SQL on GCP or RDS on AWS, takes
backups, restores to a point in time and fails over by itself, where EHOS takes no backup of an
application's database (#249). The servers on those clouds exist
([D-83](0083-a-server-on-aws-is-an-ec2-graviton-instance-and-on-gcp-a-compute-engine-instance-each-made-by-its-own-module.md)).

Four things EHOS relies on do not hold for a database outside the installation:

- **Provisioning.** The operator makes every role and schema through CloudNativePG's objects
  (`DatabaseRole`, `Database`), and reads the version from the `Cluster`'s status
  (`Ehos.Operator.DeploymentController.Data`). None of them exists there.
- **Who connects.** The operator never connects to a database and may not read a Secret in
  `ehos-data` (D-55, [D-60](0060-ehos-database-apart-and-confined.md)). The governance plane holds
  no role that makes or drops an application's roles, and does not say where a database is. A
  governance plane someone has taken over already reaches every application's data
  ([D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md));
  it should gain nothing more by this.
- **The network.** An environment's rule to its database selects the instance's pods, and
  admission refuses an `ipBlock` in any rule the operator writes in an environment (D-136). The proxy an application
  reaches outside hosts through checks the name in the TLS handshake
  ([D-135](0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)),
  and PostgreSQL starts TLS only after a request in plain text, which Postgrex 0.22.4 sends
  (`msg_ssl_request` in its `protocol.ex`).
- **Trust.** Every workload and Job verifies the server against the installation's data CA
  (D-59). A cloud's database presents the cloud's.

A fifth is a person. Since this record was first written, a person's data session
([D-116](0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md),
[D-149](0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md),
[D-171](0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md))
has been decided, and built as far as the session and its end, on what EHOS holds on its own
instances and does not hold on another's:

- the instance's network rules, which keep it off the network outside the cluster: a session's
  role signs in by the data gateway's way or from an environment's pod, and from nowhere else;
- one data CA, which `ehosctl` is to keep from a person's first login and take no other in place
  of (D-149; the data gateway and `ehosctl`'s commands are not built yet);
- CloudNativePG, which makes the role of a session opened alone within two seconds
  ([D-177](0177-a-session-opened-alone-signs-in-within-2-seconds-and-50-opened-together-within-30-seconds-while-cloudnativepg-makes-their-roles.md));
- a keeper that signs in with a certificate, from its own pods alone, and ends a session's
  connections at its time
  ([D-178](0178-the-keeper-reaches-every-pod-of-an-instance-through-a-headless-service-the-chart-writes-beside-each-cluster.md));
- the instance's settings, which keep connections for the applications and log every sign-in.

D-171 removed the one role that reached every schema of an instance, with a password that stayed.
A session on a database outside needs a part that stays up to end it at its time, and that part
would hold a password all the time: the managing role's, which reaches every schema again, or
that of a role with `pg_signal_backend`, which can end any connection but a superuser's on a
server the company may share (D-171 gives both ways). And a cloud already gives people a way in
of its own, with its identities and its log.

## Decision drivers

1. One application × environment cannot read or change another's data
   ([P-3](../TESTING.md#a1-the-nine-properties)), wherever the database runs.
2. A governance plane or an operator that someone has taken over gains no new reach: not another
   database, not an address of their choice, not the managing role.
3. No superuser anywhere, as on the managed instances (D-54).
4. The application does not change: `ehos.yaml` names no server, and the same image runs on either
   provider (D-54, drivers 3 and 4).
5. One mechanism for every cloud. PostgreSQL's own SQL and TLS are the same on Cloud SQL, on RDS
   and on a server the company runs.
6. A deployment that cannot get its database is refused before anything is written
   ([FM-28](../TESTING.md#environments-and-promotion)), with a reason a person can act on.
7. EHOS promises of a database only what it can hold there. What it cannot hold it says, where
   the person who relies on it reads it.

## Considered options

Where the facts of the database come from:

1. **The chart's values**, with the managing role's password in a Secret the administrator makes.
2. **The console and the API**, by whoever holds `ehos.resource.manage`.

Who runs the SQL that CloudNativePG ran:

1. **A provisioning Job** of EHOS's image in `ehos-data`, as the managing role.
2. **The operator connects itself.**
3. **A controller per cloud** (Crossplane, a Terraform operator).

How a workload's traffic gets there:

1. **A network rule to address ranges the chart lists**, and TLS that verifies the name and the CA.
2. **The application's proxy** (D-135).
3. **A relay in `ehos-data`** that forwards TCP, which environments reach as pods.
4. **A sidecar of the cloud's**, such as the Cloud SQL Auth Proxy.

How a person reaches an application's data there:

1. **By the provider's own means, outside EHOS.**
2. **A data session of EHOS's**, through the data gateway, as on an instance EHOS runs.
3. **EHOS decides, and gives a cloud identity the right for a time.**

## Decision outcome

Chosen: **the chart's values**, **a provisioning Job** and **a network rule to the listed address
ranges**, because together they add a provider, the same on every cloud, in which neither the
governance plane nor the operator holds the managing role's password or says where a database
is. And **the provider's own means** for a person, because every guard of a data session rests
on something EHOS holds only on its own instances, and a session there would need a part that
stays up and holds a password, the managing role's or one that can end connections across a
shared server. A database outside the installation is a resource for workloads. The operator gains three rights, each held by admission: to write Jobs in `ehos-data`, as the
pods EHOS's code makes; to write an `EhosResource`'s status; and to write, in an environment, a
rule to a range the chart listed.

**The resource.** `postgres` gains a second provider, `external`. The chart's values list each
one under `dataResources.external`, beside `dataResources.postgres`:

- `name` and `version`, as an instance has;
- `host`, `port` and `database`, the one database EHOS is given there;
- `ca`, the certificates that signed the server's, in PEM;
- `addressRanges`, the IPv4 ranges the database answers from: its subnets, since a managed
  database changes address when it fails over;
- `managingRoleSecret`, the name of a `kubernetes.io/basic-auth` Secret in `ehos-data` that the
  installation's administrator makes. The chart never holds a password, and refuses a name under
  the prefix the operator may write (`ehos-role-`) and the one EHOS 0.24.0 to 0.28.0 wrote
  (`ehos-sessions-`);
- `administratorRole`, optional: the administrator's own role there, which is given the right to
  grant each schema's two groups (below). The chart refuses a name that starts with `ehos_`.

The chart refuses one name in both lists, `dataResources.postgres` and `dataResources.external`.

Only the resource's name crosses the governance plane: a deployment's spec names it, as today,
and the operator and every Job take the host, the port, the database, the CA, the ranges and the
`administratorRole` from what the chart rendered for that name.

`Ehos.Resources.register/1` registers it as it registers an instance, with `host`, `port` and
`database`, which hold no secret. No person registers a resource, as today. The resource's class ([D-57](0057-several-production-environments-and-resources-apart.md)), its
bindings, the schema `ehos_<application>_<environment>` and the two roles
([D-63](0063-schema-names-carry-ehos-and-fit-when-chosen.md)) are unchanged.

**A database that resource bindings name.** The connection, the CA and the ranges come from the
chart alone, so an entry that left the list would take a bound workload's way to its data, and
one whose `host`, `port` or `database` changed would point it at a database where its schema is
not. Three things answer that:

- An upgrade that removes such an entry, or changes one of the three, is refused before the
  chart's objects change. The release task cannot be where: it runs in the governance plane's
  pod after Helm has applied the release and after the migrations, so it would only find what
  has already happened. The plan's step says what refuses it, a hook of the chart before the
  upgrade or the installer's command, each reading the resource bindings, and shows it. The
  release task refuses it too, as the last check: the new governance plane does not start, the
  old one keeps serving, and the administrator puts the entry back.
- The guide says to list a name the administrator controls, not the provider's endpoint: a
  restore to a point in time makes a new instance with a new endpoint, and the name is then
  pointed at it with no change to the chart.
- EHOS cannot tell one database from another behind one name. So the governance plane records
  when a binding's first deployment had its data ready, and says so in each later deployment;
  the provisioning Job, told so, makes no schema that is not there, and the deployment fails
  saying why, where it would have started on an empty schema. This is the governance plane's and
  the operator's word, so it guards against a mistake, not against either taken over.

A CA and the ranges may change while bindings name the resource: a CA rotates and a subnet is
added. A range taken away takes a bound workload's way as a removed entry would, and that is the
administrator's to get right; the upgrade's own record is what shows it.

**The managing role.** The administrator makes one role for EHOS with `CREATEROLE`, `CREATE`
on that one database and a connection limit, and nothing else: no membership in a predefined
role, and no `ADMIN OPTION` on one. The managing role is not a superuser, not a member of
`rds_superuser` or `cloudsqlsuperuser`, and may not create databases. EHOS creates, alters and
drops only roles and schemas whose names start with `ehos_`. PostgreSQL 16 is the floor: before
it, `CREATEROLE` could grant itself any role but the superuser. No pod of EHOS's but a Job
mounts its password, and a Job only while it runs: the check each hour, a first deployment and a
removal.

The administrator's own preparation, which the guide gives as SQL, takes `TEMPORARY` on the
database from `PUBLIC` and `CONNECT` on the server's other databases, which the chart's bootstrap
does on a managed instance, and `CREATE` on the database from `PUBLIC` where someone granted it.
A managed instance's `pg_hba` admits application roles to one database, over TLS alone; there,
only this preparation and the server's own setting do.

**The object and its check.** The chart writes an `EhosResource` for each entry, in `ehos-system`
([D-28](0028-cluster-api.md)), once its definition is there: the chart ships its definitions as
templates, so the plan's step shows on a new cluster how (a hook after install and upgrade, or the
definitions installed first). The governance plane's `Role` gains only the right to read it. The
operator realises it as a check Job in `ehos-data`, run when the object changes and once an hour,
one at a time for a resource, whose result it writes to the object's status. The check connects as
the managing role and reports: the database answers; its certificate verifies by name against
`ca`; the server refuses a connection without TLS; PostgreSQL is 16 or later; the managing role is
as above, a member, itself or through another role, of no role but those it made; `PUBLIC` holds no `CREATE` or `TEMPORARY` on the database, and no `CONNECT` on
another that takes connections, a provider's own aside. The status is the operator's word, so it
guards against a mistake, not against an operator someone has taken over. The governance plane
reads the status
([D-90](0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md))
and refuses, recorded, a deployment bound to a resource whose check does not pass.

**Provisioning.** For a binding on an `external` resource the operator writes the two roles'
passwords as it does today, into `ehos-data` and the environment, and then a provisioning Job in
`ehos-data`: EHOS's image, connected as the managing role from the administrator's Secret, which
it names and never reads. The Job makes the owner role and the runtime role with their connection limits, and
the schema owned by the owner role. From PostgreSQL 16 a role that makes
another holds `ADMIN OPTION` on it and may not act as it, so the Job grants the managing role
`SET` on the owner role to make the schema, and takes it back in the same transaction.
It makes the
schema's two group roles ([D-171](0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md)), without login, with them; the grants Job grants to them as on a managed instance, and a
removal that reclaims drops them with the two roles, marked the same way. EHOS makes no role a
member of a group there but the managing role, which made the group and holds it by that, and
the one the next sentences name. The groups are
what the administrator grants to a person's own role, so a
person gets one schema's tables, to read or to write, and not every schema's. From PostgreSQL 16
only a role with `ADMIN OPTION` on a group may grant it, and the managing role, which made it,
is the one that holds it. So the Job grants each group to the entry's `administratorRole`
`WITH ADMIN TRUE, INHERIT FALSE, SET FALSE`: the administrator grants a group as themselves and
never signs in as the managing role. The grant gives that role no read, and whoever holds it can
give themselves one with a statement, or the group to any role: it is the database's
administrator's, and it reaches every schema there. The check makes the grant again each hour
on every group, so a role named later gets it, and refuses a resource whose `administratorRole`
is not there, is the managing role, or is a role the provider gives every user. A role taken
out of the value keeps what it was granted; the plan's step says what takes it back, with what
that role granted, without a person signing in as the managing role. Without an
`administratorRole` only the managing role can grant a group, and nothing of EHOS does. The Job sets
`createrole_self_grant` empty on its connection, so the managing role inherits no role it makes.
It sends each password as the SCRAM-SHA-256
verifier it computes, never in clear, since a statement can reach the logs of a server EHOS does
not configure. It refuses a schema another role owns and a schema whose roles are gone, which
CloudNativePG's objects told the operator before. Every Job has a deadline, a time after which it
is removed, and a timeout on its connection. The grants Job then runs as the owner role, as today. A removal that reclaims
([D-100](0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md))
runs the reclaim Job as today, then the provisioning Job to drop the two roles. The Job marks a
role as one to drop only when it creates it, never on a role that exists, and drops only a role
so marked: what admission holds today for a `DatabaseRole`'s label (D-101) is held here by the
Job's code, which admission holds the operator to. The mark is one only the managing role can
write, such as the role's comment, and the drop is PostgreSQL's plain one, which refuses a role
that still owns anything: the Job never drops or reassigns what a role owns. As D-101 says of
the label, this does not stop an operator someone has taken over from making a role for a name
that does not exist yet, marked. The operator still connects to no database.

**Admission in `ehos-data`.** A Job there is admitted only as the pod EHOS's code makes, the
whole of it: EHOS's image; a command EHOS names (the check, the provisioning); the host, the
port, the database, the CA and the `administratorRole` the chart rendered for the resource it
names; beyond those, only
the variables EHOS's code sets, by name, each held to a pattern, with no other variable,
argument or volume; no Secret but the roles', that resource's `managingRoleSecret` and the
installation's pull credential; one container, no init container, no service account's token;
the one label the chart's rule for these Jobs selects by, and none CloudNativePG's objects or
the instances' rules select by. No CronJob is admitted. The operator's right to write a Job is
then not a right to run code or a statement of its choice as the managing role, or to point one
elsewhere. When the installation has a pull credential, its copy in `ehos-data` is the
installer's to make, as the credential itself is: the chart holds only its name.

**The network.** An environment's rule to an `external` resource is an `ipBlock` for each of its
`addressRanges`, on its `port`. This is D-136's one exception: admission admits an `ipBlock` in
an environment only when it equals a range the chart listed for a resource, on that resource's
port, and the chart writes the list into the policy, as it writes the pods' selectors. The
chart takes IPv4 ranges alone and refuses the link-local range (`169.254.0.0/16`, where
a cloud serves instance metadata), loopback, and a prefix shorter than `/20`. A range that
overlaps the cluster's own pods, services or nodes is refused too; the chart does not know those
ranges today, so the plan's step says what computes it. The Jobs' pods in `ehos-data` get a rule
to the same ranges, written by the chart, beside what every pod there already reaches.

**TLS and trust.** Every connection verifies the server's name and its certificate, against a
bundle of that resource's `ca` alone (`ehos-data-ca-<resource>`, a trust-manager `Bundle` the
chart writes, as it writes every other), mounted where `ehos-data-ca` is mounted in the pods bound to that resource. A workload on a
managed instance does not start to trust a cloud's CA. The workload is given the same
`DATABASE_URL`, with the resource's host, port and database (D-56).

**What EHOS does not take on.** Backups, restore, failover, upgrades and the settings of the
database are its provider's and the administrator's, and the console says so. Moving a used
binding to another resource stays its own record (D-54). EHOS's own database is never a resource
(D-60). A cloud's identity instead of passwords, for a workload, is not decided here.

**People.** EHOS opens no data session on an `external` resource.

- A request for one is refused and recorded, as the governance plane refuses one today for any
  provider but CloudNativePG (`outside_installation`). Its reason says that the database is
  outside the installation and that its provider gives the way in; `ehosctl db connect` and
  `db tunnel` will print it, with the two groups' names.
- The operator makes no Secret and no role for an `EhosSession` whose resource binding is on an
  `external` resource, ends it, and holds no rollout for one: a governance plane someone has
  taken over, which can still write the object, gains nothing by it.
- The data gateway gets no way to the listed ranges, `ehosctl` is handed no CA but the
  installation's (D-149), and no keeper signs in there. The managing role asks for no `pg_signal_backend` and
  no `pg_use_reserved_connections`.
- Who reaches the data there is the administrator's and the provider's to decide and to record:
  the provider's identities, its tunnel, its log. The guide says how: a role of the person's
  own, made by SQL or as a cloud identity and never a role the provider gives every user, made a
  member of one group of one schema `WITH INHERIT TRUE, SET FALSE`: the group's rights reach the
  person also where their role is `NOINHERIT`, which a grant that names no `INHERIT` would follow
  and so give nothing, and the person cannot take the group on, so nothing they make belongs to
  the group; with a connection limit, which the person
  cannot lift; and with default times after which a statement and an idle transaction end, which
  stop a mistake and which the person can change.
- The check reads who is a member of each group and puts it in the `EhosResource`'s status: for
  each group how many, and up to twenty names, each with whether it may grant the group, inherits
  it or may take it on. The console and the API show it to whoever holds `ehos.resource.manage`
  and to nobody else: a name there can be a person's address. It is the operator's word, read
  once an hour, of direct members alone.
- The console says, on the resource's page, where an environment is bound to it, and where
  `ehos.data.read` and `ehos.data.write` are bound for such an environment, that EHOS does not
  decide or record who reaches this database's data.

This narrows D-87's "reaching an application's data is EHOS's decision", D-116's session and
D-149's three rules to the instances EHOS runs, and leaves D-171's rule for a session on a
database outside unused.

**The threat model.** With this record accepted, the
[threat model](../architecture/cross-cutting/threat-model.md) gains the boundary to a database
outside the installation, and the rows this record touches change with it.

### Consequences

- Good, because the administrator can keep applications' data off the server that runs them, and
  get a provider's backups and failover.
- Good, because the seam D-54 named is swapped once, and an application does not change.
- Good, because neither the governance plane nor the operator holds the managing role's password
  or chooses where a workload's database traffic goes.
- Good, because no part that stays up holds the managing role's password, the data gateway
  reaches nothing outside the cluster, and `ehosctl` trusts no CA beyond the installation's.
- Bad, because in an installation that puts production on a database outside, who reaches
  production's data is decided in the cloud's identities and not in EHOS's role bindings, and
  EHOS's audit record does not show it. A role binding of `ehos.data.read` at such an environment
  opens nothing, and its absence does not mean nobody reaches the data; taking a binding away, or
  disabling a person in EHOS, takes nothing away there. The console says so where bindings are
  made, and shows the groups' members as the check last read them.
- Bad, because a deployment cannot end a person's connections there, as it does a session's
  (D-149): a person's open transaction can hold a lock that a migration, or a teardown's drop of
  the schema, waits for. The times the guide gives the person's role are defaults the person can
  change, so they stop a mistake and nothing else.
- Bad, because the applications lose the connections D-149 keeps for them on an instance EHOS
  runs: their roles are members of no reserved pool there, and people's connections, and EHOS's
  own Jobs', count against the one limit the provider sets. A person's role's connection limit
  is what bounds it, and it is the administrator's to set.
- Bad, because a person can make large objects, as any role can: they belong to the person, grow
  until the access ends, and keep that person's role from being dropped.
- Bad, because a person's access there lasts until the administrator takes it back, where a
  session ends within eight hours.
- Bad, because a developer has two ways in: `ehosctl db connect` where EHOS runs the instance,
  the provider's tool where it does not, with an account in the cloud and a way to the database's
  address.
- Bad, because adding a database is a change of the chart's values and an upgrade, by whoever has
  the cluster, not a form in the console. `ehosctl` gets a command for it.
- Bad, because D-136's rule loses its simplest sentence. An address range is a peer nobody can
  see into: whatever else answers in the listed subnets on that port is reachable by a bound
  workload. Admission ties a range to the chart's list, not to the environment's resource
  bindings, which it cannot read: an operator someone has taken over can open any environment to
  any listed range, as it can select any instance's pods today. The roles' passwords stand then
  against a workload, not against that operator, which can replace one, as below. The guide says to give the database a subnet of its own; the prefix floor and the
  port bound the mistake.
- Bad, because the managing role's password is a credential that lasts, in a Secret in the
  cluster, where a managed instance has none. Whoever has the cluster's administration reads it,
  as they read everything today, and so do cert-manager's controller and CloudNativePG's
  operator, which read the Secrets of every namespace
  ([D-117](0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md)).
  The administrator rotates it by changing the role and the Secret.
- Bad, because the `administratorRole` reaches every application's data on that database: with
  the right to grant a group it can grant one to itself, and with the provider's `CREATEROLE` it
  can change or drop a group, its mark too. It is one more credential worth every schema, beside
  the managing role's, though the database's administrator holds the server already. A grant it
  makes to itself shows in the members the check reads.
- Bad, because the managing role administers every role it makes, so whoever holds its password
  reaches every application's data on that database. On a managed instance no role of EHOS's
  does: CloudNativePG makes the application's roles.
- Bad, because an operator that someone has taken over can run the provisioning Job for a binding
  that was never decided, and so make `ehos_` roles and schemas, or replace a role's password. It
  can do that through CloudNativePG's objects today (D-55). What it can drop is held by the Job's
  code and not, as today, by admission reading a label.
- Bad, because EHOS writes PostgreSQL administration of its own, which D-54's sixth driver
  avoided where CloudNativePG had it. It is tested against a real PostgreSQL.
- Bad, because the line between production and non-production (D-57) is drawn outside by
  passwords alone when two resources share a server or a subnet: roles are the server's, and a
  range admits whatever answers in it. The guide says a server and a subnet for each class.
- Bad, because EHOS's own database, when it is an external one (D-60), can sit on the same server
  or subnet as a listed resource, where every bound workload then has a way to it. The chart
  cannot see that; the guide says to keep it apart.
- Bad, because the check does not report where the database takes connections from. On a managed
  instance `pg_hba` and the network rules are EHOS's; outside, a password that leaked, the
  managing role's or an application's role's, may work from wherever the provider's network
  admits. The listed
  ranges bound only what leaves the cluster. The guide says to prefer a private address and to
  admit, at the provider's own firewall, the addresses of the machines that run EHOS alone.
- Bad, because the check each hour, every first deployment and every teardown open a connection
  as the managing role, against a limit the provider sets. The role's own connection limit
  bounds it.
- Bad, because the traffic leaves the cluster, where a new pod is unconfined for a moment
  ([G-23](../ADR.md#g-23)): in that moment any pod on the node reaches the database's port. TLS
  and the roles' passwords are what stands then, as for anything else outside.
- Neutral: applications on one database still share its catalogue, its connections and its locks
  (D-54), and the provider, not EHOS, sets how many connections there are (#536).

### Confirmation

To be written with the plan's steps; none exists yet.

- A cluster test with a PostgreSQL outside `ehos-data` and outside CloudNativePG, standing for a
  cloud's: an application bound to it migrates as its owner role and serves as its runtime role;
  the runtime role cannot change the schema or read another application's
  ([P-3](../TESTING.md#a1-the-nine-properties)); the workload reaches no address outside the
  listed ranges.
- A cluster test, as the operator's account: a rule with an `ipBlock` the chart did not list and
  a listed range on another port are each refused; so is a Job in `ehos-data` with another
  image, another command, another Secret, another host, a variable EHOS's code does not set, a
  second or an init container, a service account's token or a label of CloudNativePG's, and a
  CronJob.
- The provisioning, against a real PostgreSQL: a role that was there before is not dropped, a
  role that owns something is not dropped, no statement holds a password in clear, a
  provisioning that fails leaves the managing role no membership, and one told that the
  binding's data was ready makes no schema.
- An upgrade that removes an entry a resource binding names, or changes its `host`, `port` or
  `database`, is refused before any object of the chart changes.
- The check, against a real PostgreSQL: a superuser as managing role, a managing role that is a
  member of `pg_read_all_data`, PostgreSQL 15, a certificate another CA signed, a server that
  takes a connection without TLS, and `PUBLIC` holding `CONNECT` on another database each fail it,
  and a deployment bound to that resource is refused and recorded
  ([FM-28](../TESTING.md#environments-and-promotion)).
- The chart's tests: each refused range, each refused name of a `managingRoleSecret` and of an
  `administratorRole`, one name in both lists, and no
  rule from the data gateway or the keeper to a listed range.
- A request for a data session on an application × environment bound to an `external` resource
  is refused and recorded with its reason, and no `EhosSession` is written
  (`test/ehos/data_access_test.exs`); and, as the governance plane's account on a cluster, an
  `EhosSession` written for such a binding gets no Secret and no role, is ended, and holds no
  rollout.
- The provisioning, against a real PostgreSQL: the `administratorRole` can grant a group and is
  given no read by its own grant; a role granted a group `WITH INHERIT TRUE, SET FALSE` reads
  through it, also when it is `NOINHERIT`, and makes nothing that belongs to the group; and the check gives a group made before the role was named its grant.
- The members the check reads are returned to a person with `ehos.resource.manage`, and not to
  one who may only read environments or to a deployment's credential.
- A run on Cloud SQL and one on RDS, recorded on the step's issue.

## Pros and cons of the options

### The chart's values

- Good, because the facts and the network's reach are rendered by the chart, which neither plane
  writes.
- Good, because it is how an instance is listed and registered today.
- Bad, because it needs the cluster's administration and an upgrade.

### The console and the API

- Good, because a person adds a database where they manage the others.
- Bad, because the managing role's password passes through the governance plane, and the address
  ranges become something `ehos.resource.manage`, or a governance plane taken over, can set.

### A provisioning Job

- Good, because the operator connects to nothing and reads no Secret, and the statements are
  EHOS's, the same on every provider.
- Bad, because it is one more Job to wait for at a first deployment, and admission must hold it.

### The operator connects itself

- Good, because it is the least code and the fastest.
- Bad, because the operator would hold the managing role's password and a connection to every
  application's data, which D-55 and D-60 keep from it.

### A controller per cloud

- Good, because a cloud's own API could also make the instance.
- Bad, because it is another controller with cluster-wide rights and a cloud credential, one
  implementation per cloud, and none for a database the company runs itself.

### A network rule to listed address ranges

- Good, because it needs no component in the path, and Kubernetes' own rule enforces it.
- Bad, because it is the exception to D-136, and a range is coarser than a pod.

### The application's proxy

- Good, because it would reuse D-135 whole.
- Bad, because it cannot check a name PostgreSQL has not sent yet: direct TLS needs PostgreSQL 17
  on both sides, and Postgrex does not offer it.

### A relay in `ehos-data`

- Good, because D-136 stays as it is: environments reach pods, and only the relay, which the
  chart writes, reaches the range.
- Bad, because the workload would connect to the relay's name and verify a certificate issued for
  the database's, which a `DATABASE_URL` cannot say; and every query crosses a component that can
  fail and must be sized.

### A sidecar of the cloud's

- Good, because the cloud's identity replaces passwords.
- Bad, because it is one per cloud, and puts a cloud credential in every workload's pod.

### By the provider's own means, outside EHOS

- Good, because nothing is promised that EHOS cannot hold, and the cloud's identities, tunnel
  and log are built for this.
- Good, because the managing role's password is mounted only by a Job: the check, a first
  deployment and a removal.
- Bad, because production's data leaves EHOS's decision and its record, and a deployment cannot
  end a person's connections.

### A data session of EHOS's

- Good, because one decision, one record and one command cover every database.
- Bad, because a session's role signs in from wherever the provider's network admits, past the
  gateway and its check every fifteen seconds; `ehosctl` would take a cloud's CA on the
  governance plane's word; a Job is unlikely to make a role within D-177's two seconds for a session opened alone; and what ends a
  session at its time would hold, all the time, the managing role's password or that of a role
  with `pg_signal_backend` on a server the company may share.

### EHOS decides, and gives a cloud identity the right for a time

- Good, because the decision and its record stay in EHOS and the way in is the cloud's.
- Bad, because EHOS would hold a credential of the cloud, with one implementation for each, the
  reason a controller per cloud lost above.

## More information

Decided under [#1543](https://github.com/EmpoweredHouse/eh-os/issues/1543), the first step of the
plan [a database outside the installation as a resource](../plans/a-database-outside-the-installation-as-a-resource.md).

Not checked yet, and the plan's run on each cloud settles it: whether Cloud SQL's certificate
verifies by name; which CA each provider needs and how it rotates; whether an administrator who
is no superuser there can take `CONNECT` from `PUBLIC` on the databases the provider owns, or
which of those the check must leave aside; whether a private address can be held to the
addresses of the machines that run EHOS; whether each provider's password rules take a role made
with a ready verifier; whether a cloud identity's role can be made a member of a group
`WITH INHERIT TRUE, SET FALSE` there, and whether the administrator's role there, which is no superuser, can
be given `ADMIN OPTION` on a group and grant with it; and which roles a provider gives a user it
makes itself, since a group granted to one of those reaches more than one schema's tables. A check that cannot pass on a provider refuses every deployment there,
so the check's list is settled by those runs before a release offers it.

Revisit when Postgrex offers PostgreSQL 17's direct TLS, which would let the application's proxy
carry the connection and close D-136's exception; when a second kind of resource is needed
outside the installation, which should reuse `EhosResource` and the listed ranges; and when a
company needs who reached production's data there to be in EHOS's record, which is a decision of
its own, made with what the runs on the clouds showed.
