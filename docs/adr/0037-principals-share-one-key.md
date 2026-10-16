---
status: accepted
date: 2026-09-24
decision-makers: [Emil]
---

# D-37 · Every principal is one row in `principals`, whose key its person or agent shares, and the release command that invites the first person makes them administrator

## Context and problem statement

[D-31](0031-roles-and-the-union-credential.md) settled the model: roles are bound to principals in a
scope, and a credential carries the union. It left open how a principal is stored. Stage 4 needs
the answer in step 2, before anything refers to principals, because four things will:

- role bindings (step 2 and step 4);
- the audit record, whose rows name who acted (step 5, [FM-21](../TESTING.md#authority));
- the credential's `sub` claim ([D-33](0033-credential-format-and-keys.md)), which applications store
  in their own audit tables ([D-34](0034-verifier-in-ehos-contract.md));
- an agent's owner ([FM-18](../TESTING.md#authority)).

Stage 4 has two kinds, people and agents. [ARCHITECTURE.md §4.1](../architecture/ARCHITECTURE-legacy.md#41-who-can-act)
names three more, which come with [G-2](../ADR.md#g-2) and [G-3](../ADR.md#g-3). People already
exist: step 1 generated the `people` table with `phx.gen.auth`, keyed by a UUID.

Once `sub` values sit in applications' databases and in an append-only audit table, changing what
identifies a principal means rewriting data EHOS does not own or may not change. Whatever is chosen
here is costly to reverse.

A second question comes with the first binding: how the first person becomes `ehos.administrator`.
D-31 says it happens through a release command run inside the governance plane's container, and
leaves the mechanics to the plan. Without it, nobody could bind anything.

## Decision drivers

1. A binding, an audit row or a credential can name any principal, and the database refuses one
   that does not exist.
2. The identifier never changes, and the same identifier means the same principal everywhere: in
   EHOS, in a token, in an application's audit table.
3. Adding a kind of principal (G-2, G-3) adds a table, not a column to every table that refers to
   principals.
4. The code `phx.gen.auth` generated keeps working as generated: people keep their keys, and
   sessions and tokens still refer to `people.id`.
5. A new installation reaches its first administrator without the console and without a mail
   server ([D-35](0035-people-join-by-invitation.md)).

## Considered options

For the principal:

1. **One `principals` table, whose key each kind's table shares.** `principals` holds `id` and
   `kind`, and `people.id` is both the primary key of `people` and a foreign key to `principals.id`.
   Every other table refers to `principals.id`.
2. **A polymorphic reference.** Bindings and audit rows carry `principal_kind` and `principal_id`,
   pointing at `people` or `agents` with no foreign key.
3. **One column per kind.** Bindings and audit rows carry `person_id` and `agent_id`, each a
   foreign key, with a check that exactly one is set.

For the first administrator:

1. **The release invitation binds `ehos.administrator` of the whole platform when nobody holds it.**
2. **A separate release command** that binds `ehos.administrator` to a named person whenever it is
   run.
3. **A chart value** naming the first administrator's email, applied by `bin/migrate`.

## Decision outcome

Chosen: **one `principals` table whose key each kind's table shares**, and **the release
invitation binds the first administrator**.

A principal:

- `principals` has `id` (UUID) and `kind` (`person` or `agent`, with a check constraint). A row is
  never deleted while anything refers to it; disabling a person (step 4) leaves it in place.
- `people.id` references `principals.id`. A person is inserted in the same transaction as their
  principal. The people who exist before the migration get a principal with their own id, so no
  session, token or link breaks.
- An agent (step 4) is a row in `agents` with the same arrangement, plus `owner_id`, a reference to
  the person who owns it.
- Role bindings, audit rows and anything later refer to `principals.id`. A credential's `sub` is
  that id.
- The kind of a principal never changes.

The first administrator:

- `Ehos.Release.invite/1` binds `ehos.administrator` at the whole platform to the person it invites
  when no binding of that role at that scope exists. The check and the binding happen in one
  transaction under a PostgreSQL advisory lock, so two concurrent invitations cannot both make an
  administrator. The command says so when it binds.
- Later invitations through the release command only invite. From step 4, administrators invite and
  bind in the console.

### Consequences

- Good, because a foreign key protects every reference to a principal, whatever its kind, and the
  audit record cannot name someone who does not exist.
- Good, because a person's `id` is their principal's id. A `%Person{}` can be passed wherever a
  principal is expected, and nothing translates between the two.
- Good, because G-2 and G-3 add a table and a value of `kind`, and no table that refers to
  principals changes.
- Good, because a new installation needs one command to have an administrator, as it did in step 1
  to have a person.
- Bad, because inserting a person takes two inserts, and code that bypasses `Ehos.Accounts` to
  insert into `people` fails on the foreign key. That failure is intended. It is also a change to
  what `phx.gen.auth` generated, recorded as such.
- Bad, because a principal's kind needs a join to find its details. Mitigated by `kind` in
  `principals`, which answers "person or agent" without one.
- Bad, because whoever can run a command in the governance plane's container can make someone
  administrator of a platform that has none, for example after the last administrator binding is
  removed. That person can already read the database URL in the container's environment, so the
  command gives no power they do not have. Step 4 refuses to remove the last administrator
  binding, and step 5 records the binding the command makes.
- Neutral: the table is named `principals`, not `identities`. D-31 replaced identities as a
  concept, and the name follows ARCHITECTURE.md's glossary.

### Confirmation

- A migration test: people who existed before the migration still sign in, with the same id.
- A test that inserting a person without a principal fails, and that `Ehos.Accounts` never does it.
- A test that the first invitation binds `ehos.administrator` of the platform, the second does not,
  and two concurrent first invitations produce one binding.
- `Ehos.Authority.allowed?/3` takes a person, and later an agent, as the same principal.
- Step 4: removing the last `ehos.administrator` binding of the platform is refused. Step 5: the
  binding made by the release command is in the audit record.

## Pros and cons of the options

### One `principals` table, whose key each kind's table shares

- Good, because every reference has a foreign key, and adding a kind changes nothing that refers
  to principals.
- Good, because the id of a person is the id of their principal: nothing to look up or keep in
  sync.
- Bad, because two tables have to be written together.

### A polymorphic reference

- Good, because it needs no extra table and no change to `people`.
- Bad, because the database cannot check the reference. An audit row could name a principal that
  never existed, and FM-21's record is only as good as its references.
- Bad, because two ids in different tables can be equal, so a bare `sub` does not say who it is.

### One column per kind

- Good, because every reference has a foreign key.
- Bad, because each new kind (G-2, G-3) adds a column and changes the check in every table that
  refers to principals, including the append-only audit table.
- Bad, because `sub` still has to say which column it came from.

### The release invitation binds the first administrator

- Good, because installing EHOS stays one command away from a person who can do everything, as
  D-35 promised for sign-in.
- Good, because it cannot make a second administrator: once one exists, the console is the only
  way.
- Bad, because the command behaves differently the first time. The output says which happened.

### A separate release command that always binds

- Good, because it is explicit.
- Bad, because it makes any person administrator at any time, bypassing the console, the
  anti-escalation rule and, until step 5, the audit record.

### A chart value

- Good, because it is declarative and suits GitOps.
- Bad, because the value stays in the release long after it has done its job, and a later
  `helm upgrade` with a different email would either do nothing or make a second administrator.
- Bad, because the person still needs a sign-in link, which only the release command prints
  without mail.

## More information

- The model this stores: [D-31](0031-roles-and-the-union-credential.md). The claim that carries
  the id: [D-33](0033-credential-format-and-keys.md).
- Revisit when a principal has to be merged with another (for example, a person who joins through a
  company's identity provider after being invited by email). With a shared key that is a rewrite of
  references, which is why nothing is merged in v1.
