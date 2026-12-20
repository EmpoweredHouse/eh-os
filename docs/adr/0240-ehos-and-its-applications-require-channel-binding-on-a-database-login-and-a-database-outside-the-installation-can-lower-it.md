---
status: accepted
date: 2026-12-16
decision-makers: [Emil]
consulted: [Postgrex 0.23.1, D-61]
---

# D-240 · EHOS and its applications require channel binding on a database login, and a database outside the installation can lower it

Supersedes [D-61](0061-no-channel-binding-until-postgrex-has-it.md). Amends
[D-56](0056-what-a-workload-is-given-at-start.md) with one variable, and
[D-59](0059-cert-manager-issues-and-trust-manager-copies-the-data-ca.md), whose workload requires
binding through that variable, not `DATABASE_URL`.

*Amended on 17 December 2026 ([#2650](https://github.com/EmpoweredHouse/eh-os/issues/2650)), as Emil
decided:* the configuration that `ehos_app` writes reads an unset or empty
`DATABASE_CHANNEL_BINDING` as `require`, not as Postgrex's default. So on Postgrex 0.23.1 or later,
a variable that is missing by mistake keeps the binding. The cost falls on an application that
`ehos_app` 0.50.0 or later configured, on an EHOS that does not give the variable: every release
before 0.43.0. Its sign-in to a database outside the installation that cannot bind fails, and no
entry value lowers it; the way out is EHOS 0.43.0 or later and the entry's `channelBinding`. No
command warns of it: `ehosctl upgrade` warns only before a move down to such a release, and its
words describe applications that do not bind. EHOS 0.44.0, released next (0.43.0 was
not released), shortens that window; an installation leaves it when it upgrades.
The test is `ehos_app`'s `database_channel_binding_test.exs`, "is required when EHOS gives no
value, or an empty one".

## In short

An application signs in to its database with a password, over an encrypted connection. A person
who steals the key that certifies the databases can pretend to be the database. That person can
then take the password, or pass the sign-in on to the real database. The database library that
EHOS and its applications use can now tie a sign-in to its own encrypted connection. It can also
refuse a database that cannot prove that tie. With this decision, EHOS and the applications that it builds
require the tie. A proxy in front of a database that the company runs outside the installation can
make every sign-in fail. So an administrator can relax the rule for such a database.

## Context and problem statement

[D-59](0059-cert-manager-issues-and-trust-manager-copies-the-data-ca.md) closed a relay of a
workload's login with channel binding: a client that binds its SCRAM-SHA-256 login to its TLS
connection (SCRAM-SHA-256-PLUS) cannot have it relayed by an impostor that holds a certificate for
the database's name. [D-61](0061-no-channel-binding-until-postgrex-has-it.md) found that Postgrex
0.22.4 had no channel binding, accepted the relay as a risk, and said: "When Postgrex offers
channel binding, workloads require it, and this record is superseded."

Postgrex 0.23.0 added SCRAM-SHA-256-PLUS and the option `channel_binding`, with the values
`:prefer` (the default), `:require` and `:disable`. Its 0.23.1 changelog lists "Enforce require
channel binding (CVE-2026-151446)". EHOS took 0.23.1 in #2599. What each value does, in
`Postgrex.Protocol` and `Postgrex.SCRAM` of 0.23.1:

- **`:require`** refuses every login that it has not bound to its own TLS connection and checked
  with the server's signature: no TLS, no SCRAM-SHA-256-PLUS on offer, a server certificate whose
  signature has no hash for the binding, a request for a cleartext or md5 password, or an
  `AuthenticationOk` before the server proved the password.
- **`:prefer`** binds when the server offers SCRAM-SHA-256-PLUS. When it does not, over TLS, the client
  sends the flag `y`, which is signed into the login, so a relay that removes the offer fails at a server
  that supports binding. But an impostor can ask for the password in cleartext, and `:prefer`
  sends it. An impostor whose certificate has no hash for the binding makes the client fall back
  to no binding at all, and can then relay the login.
- **`:disable`** never binds.

So the risk that D-61 accepted is still open under the default: an impostor can take the
password, or relay a login. Only `:require` closes both.

EHOS logs in with a password on these connections:

- the governance plane's server and its migrations, to the governance database: a CloudNativePG
  `Cluster` that the chart makes, or a database that the installer names
  ([D-30](0030-distribution-chart-waits-and-encrypts.md));
- the Jobs of the operator to a data instance or to a database outside the installation: grants,
  reclaim, provision and the check of a database
  ([D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md)).
  They read libpq's variables, `PGHOST` to `PGSSLROOTCERT`;
- each workload, as its runtime role and its owner role, with what
  [D-56](0056-what-a-workload-is-given-at-start.md) gives it: `DATABASE_URL`, `DATABASE_SCHEMA`
  and `DATABASE_CA_CERT_FILE`. The configuration that `ehos_app` writes reads them
  ([`runtime_prod.exs.eex`](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehos_app/priv/templates/ehos_app.install/runtime_prod.exs.eex)).

The keeper signs in with a client certificate, and a person's data session goes through `psql`
or another client that `ehosctl` checks
([D-149](0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md)).
Neither uses SCRAM through Postgrex, so this record does not change them.

PostgreSQL has no setting that makes the server refuse a login without binding: each client
protects itself. A proxy in front of a database outside the installation changes what a client can
do:

- A proxy that signs the client in itself, such as PgBouncer with its own list of users, offers
  what it supports. `:prefer` works behind it; `:require` works only if it offers
  SCRAM-SHA-256-PLUS.
- A proxy that ends TLS and passes the SCRAM exchange through to a server that supports binding
  fails under both `:require` and `:prefer`. The client binds to the proxy's certificate, or sends
  `y` to a server that supports binding, and the server refuses either. Only `:disable` works.

EHOS does not know from the address whether such a proxy is in front.

## Decision drivers

1. What a record promises holds: the theft of the password in clear and the relay that D-59 meant to close are closed where
   EHOS can close them.
2. A database that EHOS runs never needs a setting for it: the safe value is the only value.
3. An installation that reaches a database through a proxy keeps working, and EHOS says that it is
   weaker.
4. An application does not change its code for it, once its configuration reads the value: what
   EHOS gives it at start decides.

## Considered options

1. **Require everywhere**: `:require` on every connection, with no setting.
2. **Require, with a switch for a database outside the installation**: `:require` on every
   database that EHOS runs; a database outside it requires binding by default, and its setting
   can lower that.
3. **Require only inside the installation**: `:require` on a database that EHOS runs, and
   `:prefer` on any database outside it.
4. **Keep `:prefer`**: supersede D-61 with a record that accepts the remaining risk.
5. **Client certificates instead of passwords**, as D-61's second option: an impostor cannot
   complete a login without the client's key.

## Decision outcome

Chosen option: **"Require, with a switch for a database outside the installation"**, chosen by the
user on 16 December 2026, because it closes the theft of the password in clear and the relay on every database that EHOS
runs and on every outside database that allows it, and it leaves a named and visible way for one
that does not.

- **The value.** A connection takes `require`, `prefer` or `disable`, and maps it to Postgrex's
  `channel_binding`. Each reader that EHOS owns refuses any other value, and takes `require` when
  the value is not set.
- **The variables.** A workload with a database gets `DATABASE_CHANNEL_BINDING`, a new variable of
  D-56. The governance plane reads the same name. The Jobs of the operator read
  `PGCHANNELBINDING`, libpq's own name, beside the other libpq variables that they read.
- **A data instance.** A workload, and each Job of the operator, on an instance that the chart
  lists gets `require`, written by the operator's code. Nothing in the chart can change it.
- **The governance database.** With `governance.database.cloudnativepg.enabled`, the governance
  plane gets `require`. With a database that the installer names, a new value `governance.database.channelBinding`
  gives the value, `require` by default. With `governance.database.tls: false`, the default is
  `disable`, and the chart refuses `require` or `prefer`, since a connection without TLS has no
  channel to bind to. When the value is not `require`, the governance plane logs a warning at
  start, and the console's installation page shows it.
- **The governance plane's URL** cannot set `ssl`, `sslmode` or `channel_binding` in its query.
  The governance plane refuses to start with one there, because Ecto would merge it over the
  chart's values.
- **A database outside the installation.** Its entry in `dataResources.external` takes a
  new key `channelBinding`, `require` by default. Its Jobs and the workloads bound to it get that value,
  and the operator's admission policy holds each Job's variable to the entry's value. `ehosctl
  resources add-database` takes the same value.
- **The check of a database outside the installation** tries `require` first, whatever the
  entry says. If the entry is `require` and the server refuses the binding, the check fails with a
  line of its own, which says why and names the value that would work. If the entry is `prefer` or
  `disable`, the check shows a line that is not a failure. It says that a holder of the database's
  authority on the path can take the password or relay a login, and tells the administrator to
  rotate the managing role's password if the path may have been held. The check's probe without
  TLS keeps `disable`, so that it still sees a server that asks for a password in clear.
- **Applications.** The configuration that `ehos_app` writes passes `DATABASE_CHANNEL_BINDING` to
  the repository's `channel_binding`, and requires `postgrex` 0.23.1 or later, the first release
  where `:require` holds. Without the variable, as with an EHOS older than this record, the
  application keeps Postgrex's default.
- **The upgrade** is a breaking change. The changelog says so, and says which value to set for a
  database behind a proxy.

### Consequences

- Good, because an impostor that does not hold the server's key, on every database that EHOS runs
  and on every outside database that keeps the default, gets neither the password in clear nor a relayed login. What it receives
  still lets it guess a password that a person chose, offline; the passwords that EHOS makes are
  random and too long for that.
- Good, because a workload's code does not change. The variable decides, and its application's
  configuration reads it once.
- Bad, because a database whose server offers no SCRAM-SHA-256-PLUS refuses every login under
  `require`. This includes a role whose password is stored as md5, which a managed cloud can give
  the installer's managing role, and a server certificate signed with an algorithm that has no
  hash for the binding, such as Ed25519. Mitigation: the roles that EHOS makes get SCRAM-SHA-256
  verifiers, which EHOS computes on an outside database and PostgreSQL computes on an instance
  under its default `password_encryption`; the data instances use ECDSA certificates from cert-manager under
  an ECDSA CA; the check of an outside database names the cause and the value that would work.
- Bad, because an installation whose governance database or outside database sits behind a proxy
  fails to sign in after the upgrade until the administrator sets its value. Mitigation: the
  changelog marks it as breaking; the check of an outside database says what to set.
- Bad, because an outside database or a governance database at `prefer` or `disable` keeps the
  risk that D-61 accepted, and at `prefer` the password can be taken. Mitigation: it is a choice
  in the chart, the check or the console shows it, and the attack needs that database's
  authority's key and a place on the path.
- Bad, because whoever holds an instance's server key is the server, as far as binding can tell,
  and can still relay a login under `require`. The keys sit in `ehos-data`, readable by
  cert-manager, CloudNativePG's operator and the instance's pods. Binding moves the risk from the
  holders of the data CA's key to the holders of a server's key; it does not remove it.
- Bad, because the new variable changes the pod template of every workload with a database, so
  each of them restarts once when EHOS is upgraded.
- Bad, because an application built before this record ignores the variable and keeps
  Postgrex's default: `prefer` from Postgrex 0.23, and no binding at all on an older Postgrex.
  Nothing shows which applications still do: PostgreSQL does not record whether a login was
  bound. Mitigation: `ehos_app`'s next release writes the configuration and the version floor.
- Neutral: Postgrex 0.23's `ssl_negotiation: :direct`, which D-170 waits for, is a separate change.
  This record does not take it.

### Confirmation

- Unit tests assert that the workload's environment, each Job's connection and the governance
  plane's repository carry `require` for a data instance, and that each reader refuses another
  value and takes `require` when the value is not set.
- A cluster test signs a workload, the grants Job and the governance plane in to CloudNativePG,
  and refuses a role that offers no SCRAM-SHA-256-PLUS, such as one stored as md5. A login that
  binds only under `prefer` would pass the first half and fail the second.
- Chart tests: `governance.database.tls: false` gives `disable` and refuses the other values; the
  admission policy holds each outside Job's `PGCHANNELBINDING` to its entry.
- Unit tests of the check of an outside database: each of Postgrex's binding errors gives the
  line of its own, the probe without TLS keeps `disable`, and `prefer` and `disable` give the
  warning line.
- A unit test refuses a governance URL with `ssl`, `sslmode` or `channel_binding` in its query.
- A test in ehos-tools checks that the configuration `ehos_app` writes passes the variable and
  requires `postgrex` 0.23.1 or later.

## Pros and cons of the options

### Require everywhere

- Good, because it has no setting, and nobody can lower it by mistake.
- Bad, because a database behind a proxy cannot be used with EHOS at all.

### Require, with a switch for a database outside the installation

- Good, because every database that EHOS runs is safe without a setting.
- Good, because a database behind either kind of proxy still works, and the check names the cost.
- Bad, because the chart and `ehosctl` carry one more value, and the governance plane one more
  warning.

### Require only inside the installation

- Good, because no outside database needs a setting.
- Bad, because an outside database that allows binding stays open to an impostor without a
  reason.

### Keep `:prefer`

- Good, because nothing changes.
- Bad, because an impostor with the CA's key can still take the password by asking for it in
  cleartext.

### Client certificates instead of passwords

- Good, because an impostor cannot complete a login without the client's key.
- Bad, because each role needs a certificate from the instance's client CA, delivered to its
  namespace without the operator reading it, as D-61 found.
- Bad, because managed clouds mostly do not offer client certificates for this, so it does not
  cover a database outside the installation.

## More information

Decided under #2597. The user's choices, and what the red team changed before the record was
accepted, are on the issue.

The code that implements it also corrects the comment in `Ehos.Operator.Grants` that says Postgrex
has no channel binding. Until that code runs, this record names how what runs departs from it:
Postgrex's default `prefer`, as its context describes, and no binding at all for an application on
a Postgrex older than 0.23, as its consequences say. That code also changes the rows of the
threat model for a workload and a Job of EHOS to a database outside the installation, with the
binding as their guard and `prefer` and `disable` as what remains.

Revisit when PostgreSQL or Postgrex offer a binding that a proxy which ends TLS can carry, or when
EHOS reaches outside databases only through a proxy of its own that does not end TLS.
