---
status: proposed
date: 2026-12-16
decision-makers: [Emil]
consulted: [Postgrex 0.23.1, D-61]
---

# D-240 · EHOS and its applications require channel binding on a database login, and a database outside the installation can lower it to "prefer"

Supersedes [D-61](0061-no-channel-binding-until-postgrex-has-it.md), and amends
[D-56](0056-what-a-workload-is-given-at-start.md) with one variable.

## In short

An application signs in to its database with a password, over an encrypted connection. A person
who steals the key that certifies the databases can pretend to be the database. If that person
also sits on the network between the two, the person can pass the sign-in on to the real one. The database library that EHOS
and its applications use can now tie a sign-in to its own encrypted connection. A relayed sign-in
then fails. With this decision, EHOS and the applications that it builds require that tie. A proxy in
front of a database that the company runs outside the installation can make every sign-in fail.
So an administrator can relax the rule for such a database.

## Context and problem statement

[D-59](0059-cert-manager-issues-and-trust-manager-copies-the-data-ca.md) closed a relay of a
workload's login with channel binding: a client that binds its SCRAM-SHA-256 login to its TLS
connection (SCRAM-SHA-256-PLUS) cannot have it relayed by an impostor that holds a certificate for
the database's name. [D-61](0061-no-channel-binding-until-postgrex-has-it.md) found that Postgrex
0.22.4 had no channel binding, accepted the relay as a risk, and said: "When Postgrex offers
channel binding, workloads require it, and this record is superseded."

Postgrex 0.23.0 added SCRAM-SHA-256-PLUS and the option `channel_binding`, with the values
`:prefer` (the default), `:require` and `:disable`. 0.23.1 fixed CVE-2026-151446: before it,
`:require` did not hold. EHOS took 0.23.1 in #2599. With `:prefer`, Postgrex binds the login when
the server offers SCRAM-SHA-256-PLUS over TLS, and falls back when it cannot. An impostor that asks
for a cleartext or an md5 password, or that offers no PLUS, still gets the login: Postgrex refuses
those only under `:require` (`Postgrex.Protocol`, its clauses on `channel_binding == :require`).
So the risk that D-61 accepted is still open, and only `:require` closes it.

EHOS logs in with a password on these connections:

- the governance plane's server and its migrations, to the governance database: a CloudNativePG
  `Cluster` that the chart makes, or a database that the installer names
  ([D-30](0030-distribution-chart-waits-and-encrypts.md));
- the Jobs of the operator to a data instance or to a database outside the installation: grants,
  provision, reclaim and the check of a database
  ([D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md));
- each workload, as its runtime role and its owner role, with what
  [D-56](0056-what-a-workload-is-given-at-start.md) gives it: `DATABASE_URL`, `DATABASE_SCHEMA`
  and `DATABASE_CA_CERT_FILE`. The configuration that `ehos_app` writes reads them
  ([`runtime_prod.exs.eex`](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehos_app/priv/templates/ehos_app.install/runtime_prod.exs.eex)).

The keeper signs in with a client certificate, and a person's data session goes through `psql`
or another client that `ehosctl` checks
([D-149](0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md)).
Neither uses SCRAM through Postgrex, so this record does not change them.

A database outside the installation can sit behind a proxy that ends TLS and opens its own TLS
connection to PostgreSQL, such as a pooler or a cloud's sidecar. A login bound to the proxy's TLS
connection cannot verify at the server, so `:require` refuses every login there. EHOS does not
know from the address whether such a proxy is in front.

## Decision drivers

1. What a record promises holds: the relay that D-59 meant to close is closed where EHOS can close
   it.
2. A database that EHOS runs never needs a setting for it: the safe value is the only value.
3. An installation that reaches a database through a proxy that ends TLS keeps working, and says
   that it is weaker.
4. An application does not change its code for it: what EHOS gives it at start decides.

## Considered options

1. **Require everywhere**: `:require` on every connection, with no setting.
2. **Require, with a switch for a database outside the installation**: `:require` on every
   database that EHOS runs; a database outside the installation requires it by default, and its
   entry can lower it to `:prefer`.
3. **Require only inside the installation**: `:require` on a database that EHOS runs, and
   `:prefer` on any database outside it.
4. **Keep `:prefer`**: supersede D-61 with a record that accepts the remaining risk.

## Decision outcome

Chosen option: **"Require, with a switch for a database outside the installation"**, chosen by the
user on 16 December 2026, because it closes the relay on every database that EHOS runs and on every
outside database that allows it, and leaves a way, named and visible, for one that does not.

- **The variable.** EHOS gives each connection that it configures a value of `require` or
  `prefer`, as `DATABASE_CHANNEL_BINDING`. This is a new variable of D-56 for a workload with a
  database. Each reader maps it to Postgrex's `channel_binding`, and refuses any other value.
- **A data instance.** A workload, and each Job of the operator, on an instance that CloudNativePG
  runs gets `require`. Nothing can change it.
- **The governance database.** With `database.cloudnativepg.enabled`, the governance plane gets
  `require`. With a database that the installer names, the chart's `database.channelBinding`
  gives the value, `require` by default. The chart refuses `require` together with
  `database.tls: false`, since a connection without TLS has no channel to bind to.
- **A database outside the installation.** Its entry in `dataResources.external` takes
  `channelBinding`, `require` by default. Its Jobs and the workloads bound to it get that value.
  With `prefer`, the check of the database shows a line that is not a failure, and says that a
  holder of the database's authority on the path can relay a login. `ehosctl resources
  add-database` takes the same value.
- **Applications.** The configuration that `ehos_app` writes passes `DATABASE_CHANNEL_BINDING` to
  the repository's `channel_binding`. Without the variable, as with an EHOS older than this record,
  the application keeps Postgrex's default.

### Consequences

- Good, because a relay of a login fails on every database that EHOS runs, and on every outside
  database that keeps the default.
- Good, because a workload's code does not change. The variable decides, and its application's
  configuration reads it once.
- Bad, because a database whose server offers no SCRAM-SHA-256-PLUS refuses every login under
  `require`. This includes a role whose password is stored as md5, and a server certificate signed
  with an algorithm that has no hash for the binding, such as Ed25519. Mitigation: CloudNativePG's
  instances store SCRAM-SHA-256 verifiers and use an ECDSA certificate with SHA-256; an outside
  database can lower the value, and its check says why a login failed.
- Bad, because an outside database at `prefer` keeps the risk that D-61 accepted. Mitigation: it is
  a choice in the entry, the check shows it each time, and the attack needs that database's
  authority's key and a place on the path.
- Bad, because an application built before this record keeps `prefer` until its configuration is
  regenerated or edited. Mitigation: `ehos_app`'s next release writes it, and the variable is there
  from this version of EHOS.
- Neutral: Postgrex 0.23's `ssl_negotiation: :direct`, which D-170 waits for, is a separate change.
  This record does not take it.

### Confirmation

- The cluster tests sign a workload, the grants Job and the governance plane in to CloudNativePG
  with `require`, and see the login succeed.
- A unit test of each reader refuses a value other than `require` and `prefer`.
- A test of the chart refuses `require` together with `database.tls: false`, and renders `require`
  for a data instance whatever the values say.
- A test of the database's check shows the line for `prefer`.
- A test in ehos-tools checks that the configuration `ehos_app` writes passes the variable.

## Pros and cons of the options

### Require everywhere

- Good, because it has no setting, and nobody can lower it by mistake.
- Bad, because a database behind a proxy that ends TLS cannot be used with EHOS at all.

### Require, with a switch for a database outside the installation

- Good, because every database that EHOS runs is safe without a setting.
- Good, because a proxy that ends TLS still works, and the check names the cost.
- Bad, because the chart and `ehosctl` carry one more value.

### Require only inside the installation

- Good, because no outside database needs a setting.
- Bad, because an outside database that allows binding stays open to a relay without a reason.

### Keep `:prefer`

- Good, because nothing changes.
- Bad, because it binds only when nobody interferes, which is when binding is not needed.

## More information

Decided under #2597. The user's choices are on the issue.

Revisit when PostgreSQL or Postgrex offer a binding that a proxy which ends TLS can carry, or when
EHOS reaches outside databases only through a proxy of its own that does not end TLS.
