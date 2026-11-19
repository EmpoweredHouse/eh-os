---
status: proposed
date: 2026-11-19
decision-makers: []
consulted: [D-54, D-63, D-170, D-171, D-187, "docs/plans/a-database-outside-the-installation-as-a-resource.md"]
---

# D-189 · On a database outside the installation, the provisioning Job grants `CONNECT` to the roles it makes, and the check asks that `PUBLIC` may connect to no database, the entry's own included

Would amend, once accepted: [D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md),
which asks that `PUBLIC` holds no `CONNECT` on another database of the server.

## Context and problem statement

D-170 makes a PostgreSQL database outside the installation a resource. Its check asks that
`PUBLIC` holds no `CREATE` or `TEMPORARY` on the entry's database, and no `CONNECT` on another
database of the server that takes connections, a provider's own aside. The roles the provisioning
Job makes, an application's owner and runtime roles, connect through `PUBLIC`'s `CONNECT` on the
entry's database: the Job grants them none of their own (`Ehos.Operator.Provision`).

So two databases of one server cannot both pass
([#1739](https://github.com/EmpoweredHouse/eh-os/issues/1739)). An administrator who lists `apps`
and `billing` of one server sees each check fail on the other: `PUBLIC` may connect to it. A
`REVOKE CONNECT … FROM PUBLIC` on `billing` takes the way in from the roles EHOS made there, and an
administrator who is no superuser cannot take it on a database they do not own. Shown on 19
November 2026 on the local stand-in: each database fit alone, each unfit beside the other. Step 6's
guide now tells the administrator to give EHOS a server of its own.

A company that runs one managed server for several databases, as RDS and Cloud SQL invite, then
needs one server for each database it lists. The plan's step 7 settles the check's list on Cloud
SQL and RDS before the development flag goes, so the rule is decided before it.

## Decision drivers

1. A workload of one entry, and a person given a group of one schema, reach that database alone,
   not another database of the server (D-170: `PUBLIC` holds no `CONNECT` on another).
2. A check that passes on one entry does not fail because of another entry of EHOS's.
3. EHOS's managing role gains no right beyond D-170's, and the administrator's preparation stays
   statements a role that is no superuser can run.
4. What EHOS makes, it can take back: a removal still drops a role with PostgreSQL's plain
   `DROP ROLE`, which refuses one that holds a privilege.

## Considered options

1. **The Job grants `CONNECT` to what it makes; `PUBLIC` connects to none.** The provisioning Job
   grants `CONNECT` on the entry's database to the owner role, the runtime role and the two group
   roles, as the managing role, which the administrator's preparation gives `CONNECT WITH GRANT
   OPTION` on that database. The check then asks that `PUBLIC` holds no `CONNECT` on any database
   that takes connections, the entry's own included, a provider's own aside. A removal takes the
   grants back before it drops the roles.
2. **One server holds one database of EHOS.** The guide and `ehosctl resources prepare-sql` say so,
   and the chart refuses two entries with the same `host` and `port`.
3. **The check counts EHOS's own databases as its own.** It leaves aside every database another
   entry lists, so `PUBLIC` may connect to each of them.

## Decision outcome

Proposed: **"The Job grants `CONNECT` to what it makes; `PUBLIC` connects to none"**, because it is
the only option where any number of EHOS's databases share a server and each still reaches no
other: the roles of `billing` cannot connect to `apps`, which the third option lets them.

The administrator's preparation (`ehosctl resources prepare-sql`, in
[ehos-tools](https://github.com/EmpoweredHouse/ehos-tools)) takes `CONNECT` from `PUBLIC` on the
entry's database too, and grants it to the managing role `WITH GRANT OPTION`, and to their own
role. The provisioning Job grants `CONNECT` on the entry's database to the owner role, the runtime
role and the two group roles, each time it runs, so a binding made before this record gets it at
its next deployment. A person's role, which the administrator makes a member of one group
`WITH INHERIT TRUE` (D-170), connects through the group's grant. A removal revokes the grants from
the four roles, as the managing role, before it drops them. The check's `publicConnect` line asks
that `PUBLIC` may connect to no database that takes connections, the entry's own included, a
provider's own aside; `publicDatabase` stays as it is.

### Consequences

- Good, because one server serves any number of EHOS's databases, and each one's roles reach that
  database alone.
- Good, because `PUBLIC` reaches no database of the server, so a role the provider or another team
  makes there reaches none of EHOS's without a grant.
- Bad, because a binding provisioned before it connects through `PUBLIC` until its next
  deployment: an entry whose administrator takes `CONNECT` from `PUBLIC` first cuts its running
  workloads off until then. The guide orders the steps: upgrade, deploy, then revoke; the check
  says which line fails until then.
- Bad, because the managing role gains `CONNECT WITH GRANT OPTION` on one database, which it uses
  only on the roles it made. It can grant it to any role, which reaches nothing it could not
  already reach through a role it makes.
- Bad, because the administrator's preparation changes, and an installation prepared before it
  fails `publicConnect` on its own database until the administrator runs the new statements.
- Neutral: whether the administrator on Cloud SQL and on RDS, who is no superuser, can take
  `CONNECT` from `PUBLIC` on `postgres`, `template1` and the provider's own databases, and grant
  `CONNECT WITH GRANT OPTION` on a database they made, is not checked yet; the runs of the plan's
  step 7 settle it, as D-170 already leaves.

### Confirmation

- Against a real PostgreSQL 16, with no superuser: the provisioning Job's owner and runtime roles
  connect to their database with `PUBLIC` holding no `CONNECT` there; a role made a member of a
  group with `INHERIT TRUE` connects; the roles of one database cannot connect to the other; a
  removal drops the four roles after it takes the grants back
  (`test/ehos/operator/provision_test.exs`, `provision_removal_test.exs`).
- The check: an entry whose database `PUBLIC` may connect to fails `publicConnect`, and two entries
  of one server, prepared by the guide's statements, both pass
  (`test/ehos/operator/resource_check_test.exs`, `test/cluster/external_resource_test.exs`).
- The runs on Cloud SQL and RDS of the plan's step 7.

## Pros and cons of the options

### The Job grants `CONNECT` to what it makes; `PUBLIC` connects to none

- Good, because it holds for any number of databases on one server.
- Good, because it also closes the entry's own database to roles that are not EHOS's.
- Bad, because it is more SQL in the Job, in the removal and in the preparation, and an ordered
  change for an installation prepared before it.

### One server holds one database of EHOS

- Good, because it needs no code in the Jobs, only a refusal in the chart.
- Bad, because a company that runs one managed server for several databases cannot list two of
  them.
- Bad, because `host` and `port` do not name a server: two names for one server, or a proxy in
  front of it, pass the chart's refusal and still fail the check.

### The check counts EHOS's own databases as its own

- Good, because it needs no grant and no change to the preparation.
- Bad, because the roles of one entry may then connect to another entry's database, which can be
  of another class: production's and a preview's data on one server, reached through `PUBLIC`.

## More information

Decided under [#1739](https://github.com/EmpoweredHouse/eh-os/issues/1739), found in step 6 of the
plan [a database outside the installation as a resource](../plans/a-database-outside-the-installation-as-a-resource.md).

Revisit when step 7 shows that an administrator on a provider cannot take `CONNECT` from `PUBLIC`
on a database the check asks about, or cannot grant it with grant option.
