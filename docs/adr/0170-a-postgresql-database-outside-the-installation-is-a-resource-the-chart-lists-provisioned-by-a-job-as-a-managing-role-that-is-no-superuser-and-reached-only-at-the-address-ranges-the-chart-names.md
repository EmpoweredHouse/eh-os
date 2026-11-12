---
status: proposed
date: 2026-11-12
decision-makers: [Emil]
consulted: [D-54, D-55, D-56, D-57, D-59, D-60, D-63, D-100, D-115, D-116, D-135, D-136, D-149, D-150, G-23, "docs/plans/a-database-outside-the-installation-as-a-resource.md"]
---

# D-170 · A PostgreSQL database outside the installation is a resource the chart lists, provisioned by a Job as a managing role that is no superuser, and reached only at the address ranges the chart names

Amends, once accepted: [D-54](0054-resources-bindings-and-a-schema-with-two-roles.md), whose
resources have a second provider; [D-55](0055-operator-realises-environments-and-deployments.md),
whose operator writes one more kind of Job and realises one more object;
[D-56](0056-what-a-workload-is-given-at-start.md) and
[D-59](0059-cert-manager-issues-and-trust-manager-copies-the-data-ca.md), whose workload is given
the CA of the database it is bound to; and
[D-136](0136-admission-holds-the-network-rules-the-operator-writes-in-an-environment-to-the-peers-ehos-names-and-runs-no-pod-there-without-its-deny-by-default.md),
whose "never an `ipBlock`" gains one exception.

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
  no credential for an application's data, and a governance plane someone has taken over must not
  gain one ([D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)).
- **The network.** An environment's rule to its database selects the instance's pods, and
  admission refuses an `ipBlock` in any rule the operator writes (D-136). The proxy an application
  reaches outside hosts through checks the name in the TLS handshake
  ([D-135](0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)),
  and PostgreSQL starts TLS only after a request in plain text, which Postgrex 0.22.4 sends
  (`msg_ssl_request` in its `protocol.ex`).
- **Trust.** Every workload and Job verifies the server against the installation's data CA
  (D-59). A cloud's database presents the cloud's.

## Decision drivers

1. One application × environment cannot read or change another's data
   ([P-3](../TESTING.md#a1-the-nine-properties)), wherever the database runs.
2. A governance plane or an operator that someone has taken over gains no new reach: not another
   database, not an address of their choice, not the managing role.
3. No superuser anywhere, as on the managed instances (D-54).
4. The application does not change: `ehos.yaml` names no server, and the same image runs on either
   provider ([D-51](0051-ehos-yaml-is-defined-by-ehos.md), D-54 driver 4).
5. One mechanism for every cloud. PostgreSQL's own SQL and TLS are the same on Cloud SQL, on RDS
   and on a server the company runs.
6. A deployment that cannot get its database is refused before anything is written
   ([FM-28](../TESTING.md#environments-and-promotion)), with a reason a person can act on.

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

## Decision outcome

Chosen: **the chart's values**, **a provisioning Job** and **a network rule to the listed address
ranges**, because together they add a provider without giving the governance plane or the
operator anything they do not hold today, and they are the same on every cloud.

**The resource.** `postgres` gains a second provider, `external`. The chart's values list each
one under `data.external`:

- `name` and `version`, as an instance has;
- `host`, `port` and `database`, the one database EHOS is given there;
- `ca`, the certificates that signed the server's, in PEM;
- `addressRanges`, the ranges the database answers from: its subnets, since a managed database
  changes address when it fails over;
- `managingRoleSecret`, the name of a `kubernetes.io/basic-auth` Secret in `ehos-data` that the
  installation's administrator makes. The chart never holds a password.

`Ehos.Resources.register/1` registers it as it registers an instance, with `host`, `port` and
`database`, which hold no secret; a changed one is recorded. No person registers a resource, as
today. Its class ([D-57](0057-several-production-environments-and-resources-apart.md)), its
bindings, the schema `ehos_<application>_<environment>` and the two roles
([D-63](0063-schema-names-carry-ehos-and-fit-when-chosen.md)) are unchanged.

**The managing role.** The administrator makes one role for EHOS with `CREATEROLE`, and `CREATE`
on that one database. It is not a superuser, not a member of `rds_superuser` or
`cloudsqlsuperuser`, and may not create databases. EHOS creates, alters and drops only roles and
schemas whose names start with `ehos_`. The administrator's own preparation, which the guide
gives as SQL, takes `CREATE` and `TEMPORARY` on the database from `PUBLIC`, as the chart's
bootstrap does on a managed instance.

**The object and its check.** The chart writes an `EhosResource` for each entry, in
`ehos-system` ([D-28](0028-cluster-api.md)). The operator realises it: the bundle of its CA, and
a check Job in `ehos-data`, run when the object changes and on a timer, whose result it writes to
the object's status. The check connects as the managing role and reports: the database answers;
its certificate verifies by name against `ca`; PostgreSQL is 16 or later
([D-149](0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md));
the managing role is as above; `PUBLIC` holds no `CREATE` or `TEMPORARY` on the database. The
governance plane reads the status
([D-90](0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md))
and refuses, recorded, a deployment bound to a resource whose check does not pass.

**Provisioning.** For a binding on an `external` resource the operator writes the two roles'
passwords as it does today, into `ehos-data` and the environment, and then a provisioning Job in
`ehos-data`: EHOS's image, connected as the managing role from the administrator's Secret, which
it names and never reads. The Job makes the owner role and the runtime role with those passwords
and their connection limits, and the schema owned by the owner role. It refuses a schema another
role owns and a schema whose roles are gone, which CloudNativePG's objects told the operator
before. The grants Job then runs as the owner role, as today. A removal that reclaims
([D-100](0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md))
runs the reclaim Job as today, then the provisioning Job to drop the two roles. The operator
still connects to no database.

**Admission in `ehos-data`.** A Job there is admitted only when its image is EHOS's own, its
command is one EHOS names (the check, the provisioning), and the only Secrets it names are the
roles' and the resource's `managingRoleSecret`. The operator's right to write a Job is then not a
right to run a statement of its choice as the managing role.

**The network.** An environment's rule to an `external` resource is an `ipBlock` for each of its
`addressRanges`, on its `port`. This is D-136's one exception: admission admits an `ipBlock` in
an environment only when it equals a range the chart listed for a resource, on that resource's
port, and the chart writes the list into the policy, as it writes the pods' selectors. The
chart's schema refuses a range that overlaps the cluster's pods, services or nodes, the
link-local range (`169.254.0.0/16`, where a cloud serves instance metadata), loopback, and a
prefix shorter than `/20`. The Jobs' pods in `ehos-data` get a rule to the same ranges, written
by the chart.

**TLS and trust.** Every connection verifies the server's name and its certificate, against a
bundle of that resource's `ca` alone (`ehos-data-ca-<resource>`, a trust-manager `Bundle`),
mounted where `ehos-data-ca` is mounted in the pods bound to that resource. A workload on a
managed instance does not start to trust a cloud's CA. The workload is given the same
`DATABASE_URL`, with the resource's host, port and database (D-56).

**What EHOS does not take on.** Backups, restore, failover, upgrades and the settings of the
database are its provider's and the administrator's, and the console says so. Moving a used
binding to another resource stays its own record (D-54). EHOS's own database is never a resource
(D-60). A cloud's identity instead of passwords is not decided here. A person's database session
([D-116](0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md))
on an `external` resource is refused until the plan's step for it, which makes `ehos_sessions`
by the provisioning Job and opens OpenBao's and the data gateway's way to the listed ranges.

### Consequences

- Good, because the administrator can keep applications' data off the server that runs them, and
  get a provider's backups and failover.
- Good, because the seam D-54 named is swapped once, and an application does not change.
- Good, because neither the governance plane nor the operator holds the managing role's password
  or chooses where a workload's database traffic goes.
- Bad, because adding a database is a change of the chart's values and an upgrade, by whoever has
  the cluster, not a form in the console. `ehosctl` gets a command for it.
- Bad, because D-136's rule loses its simplest sentence. An address range is a peer nobody can
  see into: whatever else answers in the listed subnets on that port is reachable by a bound
  workload. The guide says to give the database a subnet of its own; the prefix floor and the
  port bound the mistake.
- Bad, because the managing role's password is a credential that lasts, in a Secret in the
  cluster, where a managed instance has none. Whoever has the cluster's administration reads it,
  as they read everything today; the administrator rotates it by changing the role and the Secret.
- Bad, because an operator that someone has taken over can run the provisioning Job for a binding
  that was never decided, and so make or drop `ehos_` roles and schemas. It can do the same
  through CloudNativePG's objects today (D-55); admission keeps it to EHOS's statements.
- Bad, because EHOS writes PostgreSQL administration of its own, which D-54's sixth driver
  avoided where CloudNativePG had it. It is three statements' worth, tested against a real
  PostgreSQL.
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
- A cluster test, as the operator's account: a rule with an `ipBlock` the chart did not list, a
  listed range on another port, and a Job in `ehos-data` with another image, another command or
  another Secret are each refused.
- The check, against a real PostgreSQL: a superuser as managing role, PostgreSQL 15, and a
  certificate another CA signed each fail it, and a deployment bound to that resource is refused
  and recorded ([FM-28](../TESTING.md#environments-and-promotion)).
- The chart's schema tests: each refused range.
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

## More information

No issue yet: the plan,
[a database outside the installation as a resource](../plans/a-database-outside-the-installation-as-a-resource.md),
opens it in its step 0, and this record names it then.

Not checked yet, and the plan's run on each cloud settles it: whether Cloud SQL's certificate
verifies by name, which CA each provider needs and how it rotates, and whether each lets
`reserved_connections` be set, which D-149 needs for people's sessions.

Revisit when Postgrex offers PostgreSQL 17's direct TLS, which would let the application's proxy
carry the connection and close D-136's exception; and when a second kind of resource is needed
outside the installation, which should reuse `EhosResource` and the listed ranges.
