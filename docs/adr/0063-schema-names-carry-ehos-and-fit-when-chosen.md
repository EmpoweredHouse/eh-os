---
status: accepted
date: 2026-10-01
decision-makers: [Emil]
consulted: [D-54, D-55, D-56, D-57, D-58]
---

# D-63 · An application's schema is `ehos_<application>_<environment>`, and a name too long for PostgreSQL is refused when the second of its two halves is chosen

Amends [D-54](0054-resources-bindings-and-a-schema-with-two-roles.md), which is accepted and is not
rewritten. D-54's resources, bindings, two roles and grants stay as they are. This record changes
how the schema's name is formed and when its length is checked.

## Context and problem statement

D-54 names the schema one binding creates `<application>_<environment>`, with `-` written as `_`,
and its roles `<schema>_owner` and `<schema>_app`. `ledger` in `production` gets the schema
`ledger_production` and the role `ledger_production_owner`. Nothing in either name says that EHOS
made it.

**Roles belong to the whole PostgreSQL instance, not to one database.** D-54 keeps each
application in its own schema of one `apps` database. Its two roles, however, share one namespace
with every other role on the server: CloudNativePG's own, and on a server EHOS does not run,
everyone else's. D-54 says to revisit it when a client's own database is registered as a resource.
On such a server, `ledger_production_owner` may already exist and belong to something else. A DBA
listing roles or sessions there cannot tell EHOS's from the rest.

**PostgreSQL keeps at most 63 bytes of an identifier** (`NAMEDATALEN` less one). Checked on
1 October 2026 against PostgreSQL 18.6, inside a transaction that was rolled back:

- `CREATE SCHEMA` with a 68-byte name succeeds. It cuts the name to 63 bytes and says so only in a
  `NOTICE`, which a client usually discards.
- A later statement naming the long name, as an identifier or cast to `name`, is cut the same way,
  so it finds the schema.
- A comparison of the long name with the catalog's as text does not cut it, and finds nothing.
  CloudNativePG reconciles the roles and schemas its objects name against the catalog, so given a
  name PostgreSQL cut, it would look for what it made under a name the catalog does not hold, and
  keep trying to create it. EHOS's operator never reads PostgreSQL; it compares names only with
  the entries it wrote into CloudNativePG's objects.

So a name that is too long either collides with another one cut to the same 63 bytes (two
applications × environments in one schema, or an owner and a runtime role made one) or is never
reconciled.

D-54 already prevents both:

- The governance plane derives the name once in `Ehos.Resources.schema_name/2`, refuses one longer
  than 57 characters (63 less `_owner`) when a binding is resolved or an administrator binds an
  application, and keeps the name on the binding.
- The database refuses a longer one (`schema_fits_its_roles`).
- The cluster checks it again without trusting the governance plane
  ([D-55](0055-operator-realises-environments-and-deployments.md)). The `EhosDeployment`
  definition has a CEL rule requiring `spec.data.schema` to be `<application>_<environment>`, and
  `Ehos.Operator.Binding.from_deployment/1` refuses any other. That is what keeps a forged
  deployment from naming another application's schema.
- The workload receives the stored name as `DATABASE_SCHEMA`
  ([D-56](0056-what-a-workload-is-given-at-start.md)) and never derives it.

What D-54 does not do is refuse early. An application's name may be 63 characters
([D-38](0038-manifest-schema-and-digest.md)) and an environment's 54 (D-55), so many pairs do not
fit. The refusal comes at the first deployment of that application to that environment, which may
be long after both names were chosen and when neither can easily change. An application's name is
the namespace of every capability and role it declares (D-38).

On 1 October 2026 the user asked for an `ehos_` prefix, and for a name that is too long to be
caught where it is defined. They first asked for a `_prod` suffix in production too, and then
dropped it (see the options).

## Decision drivers

1. No identifier EHOS creates is ever cut by PostgreSQL, and no two bindings ever share a schema
   or a role.
2. A name too long is refused as soon as it can be known to be too long, with the name that would
   not fit and the longest that would.
3. Anything EHOS creates on a PostgreSQL server is recognisable as EHOS's by someone who sees only
   the name.
4. The cluster keeps checking, without the governance plane, that a deployment names only its own
   application's schema in its own environment (D-55).
5. Applications are unaffected: they receive their schema and never derive it (D-56).

## Considered options

1. **D-54 as it is:** `<application>_<environment>`, checked when a binding is resolved.
2. **`ehos_<application>_<environment>`, checked when the second half of the name appears.** An
   environment is checked against the applications that already have a database, and an
   application's first database against the environments that already exist.
3. **The same, with `_prod` after the name in a production environment** (or `ehos_prod_` before
   it).
4. **The same as 2, with a fixed budget for each half,** so that every pair fits: about 25
   characters for an application and 25 for an environment.
5. **The same as 2, shortened with a hash when too long,** as Helm charts and Kubernetes
   controllers commonly do, and never refused.

## Decision outcome

Chosen: **option 2**. It marks every schema and role as EHOS's, keeps names whole and readable,
and refuses a long name when it is chosen rather than at a later deployment. It also keeps the
lengths D-38 and D-55 allow, and the cluster's check stays exact.

**The name.** Application `a` in environment `e` gets the schema `ehos_a_e`, the owner role
`ehos_a_e_owner` and the runtime role `ehos_a_e_app`, with `-` written as `_` as in D-54.

- `ledger` in `production-eu` gets `ehos_ledger_production_eu`.
- `ledger` in `pr-123` gets `ehos_ledger_pr_123`.
- The limit stays at 57 characters for the schema, so that `_owner` fits within 63. That leaves 51
  characters for the application's and the environment's names together, against 56 under D-54.
  Names are ASCII (`[a-z0-9-]`), so characters and bytes are the same.
- `pg_…` and `information_schema`, which D-54 refuses, can no longer be produced. The check stays.
- The cluster checks the new form exactly, as it checked the old one:
  - the `EhosDeployment` CEL rule becomes
    `self.data.schema == ('ehos_' + self.application + '_' + self.environment).replace('-', '_')`;
  - `Ehos.Operator.Binding.from_deployment/1` requires the same.

  Neither needs the environment's type, so neither depends on anything the deployment does not
  carry.

**When the length is checked.** Each refusal below is recorded with its reason
([D-39](0039-audit-record-of-platform-decisions.md)).

1. **Creating an environment** is refused when, for any application that has a PostgreSQL binding,
   its schema in the new environment would be longer than 57 characters. The refusal names the
   application and the schema, and says the longest environment name that would fit.
2. **A PostgreSQL binding for an application that has none** is refused when its schema would be
   longer than 57 characters in any environment that is not removed
   ([D-58](0058-a-removed-environment-keeps-its-row-and-frees-its-name.md)). Such a binding is
   made by the application's first deployment that needs a database, or by an administrator's
   override. The refusal lists the environments where it would not fit. So an application whose
   name is too long for one environment learns it on its first deployment anywhere, not on its
   first deployment there.
3. **Resolving a binding, and an administrator binding an application,** keep D-54's refusal for
   the binding's own environment. This covers a pair that (1) and (2) cannot see, because the
   environment and the application's first binding were created in two transactions at the same
   time. Claiming a binding at deployment does not check the length itself. It relies on (4).
4. **The database** keeps `schema_fits_its_roles`, `length(schema) <= 57`. Nothing that reaches
   PostgreSQL has not passed it.

The governance plane derives the name only in `Ehos.Resources.schema_name/2`, once per binding,
and keeps it. The cluster only checks it.

### Consequences

- Good, because every schema and role EHOS creates says so, on any server. EHOS's roles cannot
  collide with roles it did not create, as long as nothing else on that server uses the prefix.
- Good, because a name too long is refused where it is chosen, with what would fit, instead of at
  a deployment weeks later.
- Good, because applications need no change. They read `DATABASE_SCHEMA` (D-56), and the template
  uses it as the connection's `search_path` and Oban's prefix.
- Good, because the cluster's check stays exact and needs no new field.
- Bad, because the application's and the environment's names together get 51 characters instead
  of 56. Pairs D-54 accepted are now refused.
- Bad, because creating an environment now depends on the applications that exist. One application
  with a long name shortens every environment's possible name, and CI creating an ephemeral
  environment can be refused because of an application it does not deploy. The refusal names it.
- Bad, because the reverse holds too. One environment with a long name refuses the first database
  of every application whose name does not fit beside it, even one never deployed there. The
  environment can be removed only once nothing names it (D-58), and the application's name cannot
  easily change (D-38). The refusal names the environment.
- Bad, because the two early checks can miss a pair created at the same time in two transactions.
  The pair is still refused at (3), before anything reaches the cluster, so driver 1 holds and
  only driver 2's early refusal is missed.
- Bad, because a binding made before this record is no longer accepted. Its name is kept (D-54),
  but the `EhosDeployment` rule and the operator refuse the old form at its next deployment.
  Stage 5 has not been released, so only development and test databases hold such bindings. Both
  must be cleared: `mix ecto.reset` for the compose database, and `mix ehos.cluster down` and `up`
  for the local cluster.
- Neutral: a role's password Secret is named `ehos-role-` and the role's name with `-` for `_`, so
  it becomes `ehos-role-ehos-ledger-production-owner`, which repeats `ehos`. It stays far within
  Kubernetes' 253 characters, and the operator's admission policy matches on `ehos-role-`, so the
  prefix is not changed.

### Confirmation

To be written with the change:

- In `test/ehos`:
  - `schema_name/2` gives `ehos_<a>_<e>`, with `-` as `_`;
  - creating an environment whose name would make an existing database application's schema 58
    characters is refused and recorded with the longest name that fits, and one character shorter
    is accepted;
  - a PostgreSQL binding for an application that has none is refused and recorded when its schema
    would be too long in an environment other than the one it is deployed to;
  - `Ehos.Operator.Binding.from_deployment/1` refuses `<a>_<e>` and accepts `ehos_<a>_<e>`;
  - a schema of exactly 57 characters gives an owner role of exactly 63, which PostgreSQL keeps
    whole: `pg_roles.rolname` equals the name EHOS created, against the compose PostgreSQL.
- In `test/cluster`:
  - the `EhosDeployment` definition refuses `<a>_<e>` and accepts `ehos_<a>_<e>`
    (`deployment_definition_test.exs`);
  - the operator's admission policy refuses a role or a schema whose name does not start with
    `ehos_` (`operator_data_access_test.exs`).

D-54's cluster tests for FM-28 and P-3 keep their assertions. The names they and the operator's
unit tests use change.

## Pros and cons of the options

### D-54 as it is

- Good, because it is built and tested, and it leaves 56 characters for the two halves.
- Bad, because nothing says a schema or a role is EHOS's.
- Bad, because a pair that is too long is found only at its first deployment.

### Prefix, checked when the second half appears

- Good, because names are whole and readable, and every pair that coexists is checked once both
  exist.
- Bad, because creating an environment reads the applications, and an application's first binding
  reads the environments.

### Prefix and a production marker

- Good, because a dump or a log gathered from several servers would still say which schemas hold
  production data.
- Bad, because [D-57](0057-several-production-environments-and-resources-apart.md) already keeps
  production apart where it matters. A resource serves production environments or non-production
  ones, never both, and a binding across that line is refused. A production schema is never beside
  a non-production one, so the server says what the marker would.
- Bad, because the cluster could not check it. `EhosDeployment` does not carry the environment's
  type, so the CEL rule and the operator would need a new field or a read of the `EhosEnvironment`,
  and the type would have to be made immutable in the cluster.
- Bad, because a non-production environment named `x-prod` would give the same name as a
  production environment named `x`. Such names would have to be refused, in the governance plane
  and in the cluster.
- Bad, because it costs 5 more characters, and `production` gives `…_production_prod`.

### Prefix, with a fixed budget for each half

- Good, because each name is checked alone, where it is typed, and every pair then fits.
- Bad, because an application's name drops from 63 characters to about 25 and an environment's
  from 54 to about 25. That amends D-38 and D-55, and refuses names that would have fitted with
  their real partners.

### Prefix, shortened with a hash

- Good, because nothing is ever refused for length.
- Bad, because a long name no longer says which application and environment it is, which defeats
  driver 3, and a DBA cannot predict it.
- Bad, because the cluster's check would have to recompute the same hash in CEL and in the
  operator, and a shortened name can still collide.

## More information

- PostgreSQL's limit: `NAMEDATALEN` is 64 bytes including the terminator, so identifiers keep 63;
  [Identifiers and key words](https://www.postgresql.org/docs/current/sql-syntax-lexical.html#SQL-SYNTAX-IDENTIFIERS).
- What the change touches besides `Ehos.Resources` and `Ehos.Environments`:
  - the `EhosDeployment` definition (`lib/ehos/cluster/v1alpha1/ehos_deployment.ex`, and
    `deploy/charts/ehos/files/crds/ehosdeployments.yaml` generated from it);
  - `Ehos.Operator.Binding`;
  - `Ehos.Deployments`, which turns each refusal into the message a deployment reports, and the
    environments page, which shows refusal (1);
  - the moduledocs of `Ehos.Resources` and `Ehos.Resources.Binding`;
  - the console's resources page;
  - the tests that use literal schema names.
- Accepted by the user on 1 October 2026. D-54 has a note under its title pointing here,
  [ARCHITECTURE.md](../architecture/ARCHITECTURE-legacy.md#what-the-operator-makes-of-each-concept) says the new form,
  and the Stage 5 plan has the step that implements it.
- Revisit when a client's own database is registered as a resource (D-54), since another system
  may already use the prefix there.
