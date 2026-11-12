# Reaching an application's data

<!-- generated: concept data-sessions -->

**Maturity:** [Decided](../../adr/0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-116](../../adr/0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md), [D-149](../../adr/0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md), [D-150](../../adr/0150-the-operator-makes-each-instance-s-managing-role-through-cloudnativepg-once-then-lets-go-of-its-object-so-the-roles-it-makes-stay-its-own.md), [D-167](../../adr/0167-the-operator-keeps-each-instance-s-managing-role-password-in-openbao-before-it-makes-the-role-and-writes-openbao-s-connection-again-from-it-never-changing-it.md)

<!-- /generated -->

A person who needs to look at the rows behind a bug asks EHOS for a **data session**: a
time-limited way into one application's database in one environment
([D-116](../../adr/0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md)).
EHOS decides it from the person's role bindings, and records its opening, its refusal and its
end.

## A session's own role

- Each database session gets a role of its own on the instance, made and dropped by OpenBao, so the
  instance's log leads to one session and EHOS's record to its person. The application's own roles
  are never handed out.
- A session reads the schema. It writes rows only where a role binding for that one environment
  grants it. It never changes the schema's structure or calls the routines the migrations made.
- A session lasts an hour unless the person asks otherwise, eight at most. When it ends, by expiry,
  by its client, by someone ending it or by the person losing the right, its connections end and
  its role is dropped. Expiry needs nothing of EHOS's; the other ends do.
- Sessions are a person's alone, and limited per person and per instance, so the connections they
  take from an instance are bounded.

## The way in

The person's client reaches the instance through a tunnel EHOS opens for the session, never
directly: the instances stay off the network outside the cluster. The client verifies the
instance's certificate itself, so what carries the tunnel carries what it cannot read, while it
holds no instance's key.

The tunnel runs through a data gateway of its own ([D-149](../../adr/0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md)), not the governance plane, which connects to no
instance. The gateway holds no password, no key that opens the data or issues a credential, and
no access to OpenBao, and a client proves its
session with a key that never leaves `ehosctl`, so the gateway carries what it cannot read for a
client that enforces channel binding. A production environment's data is reached only by someone
bound there by name, which an administrator may do for themselves (an application's administrator
only to read): a record of who, not a second person's consent
([#1072](https://github.com/EmpoweredHouse/eh-os/issues/1072)). `ehosctl` keeps the data CA from a
person's first login on a machine, so a later false one is refused; a session's role never takes
the connections kept for the applications; and a deployment ends every open database session on
its application × environment before it runs. Port sessions, which D-116 also decided, wait for a
decision of their own ([#1070](https://github.com/EmpoweredHouse/eh-os/issues/1070)).

## What it does not protect against

- **A compromised governance plane** can mint a session on any schema, and hand a client a false
  certificate authority to read its session. With the data CA kept by `ehosctl`, it can do so only
  at a person's first login on a machine, but can still point a session at another
  instance and open a person's session with the password it handed over. It already reaches every application's data
  ([D-115](../../adr/0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)).
- **The managing role on each instance**, which OpenBao uses, can read and write every schema there.
  Whoever can change OpenBao's database roles, or holds that role's password, reaches every
  application's data on the instance, and could leave a role nothing removes. Once made, nothing
  holds its attributes, and its password rests on the Secret `ehos-sessions-<instance>`, which only
  the installation's administrator can delete: once it is gone, the operator may make it again with a
  password it chose, which the next making of the role's object would set
  ([D-150](../../adr/0150-the-operator-makes-each-instance-s-managing-role-through-cloudnativepg-once-then-lets-go-of-its-object-so-the-roles-it-makes-stay-its-own.md)).
- **A compromised operator** can make the managing role's `DatabaseRole` again: CloudNativePG then
  takes from the role its hold on the roles of every open session, which OpenBao can then neither
  renew nor drop, and which stay until someone drops them; the instances' inventory
  ([#1071](https://github.com/EmpoweredHouse/eh-os/issues/1071)) would find them (D-150).
- **A compromised data gateway** reaches every instance's PostgreSQL port: it can deny an instance
  with connections that never sign in, unseen until the instances' inventory
  ([#1071](https://github.com/EmpoweredHouse/eh-os/issues/1071)), and with an instance's key it
  reads every session to that instance, and a `db tunnel` session to another whose client does not
  enforce channel binding.
- **A session holds what its person chooses to** until something ends it: it can keep a transaction
  open and hold locks, which a deployment ends before it runs.
- **Restoring OpenBao from an older snapshot** loses the leases of sessions opened since, and their
  roles stay until someone drops them.

## What runs today

No person reaches an application's database through EHOS yet: nothing asks for a session.

What is built is the instances' side and OpenBao's:

- Each instance with a binding has the managing role `ehos_sessions`, which CloudNativePG makes
  once and then holds no more, so it keeps the roles it will make (D-150). The grants give it what
  the runtime role has, to grant on, and take the schema's routines from every role but the runtime
  role. Each instance keeps connections for its applications and `ehos_sessions`, times a sign-in
  out after five seconds, logs each sign-in with its role and prepares no transaction (D-149).
- OpenBao connects to each instance as `ehos_sessions`, verifying it against the data CA, and holds
  each binding's two roles, one that reads the schema and one that also writes its rows. A
  credential issued on one works until its lease ends; revoking the lease ends its connections and
  drops its role. A deployment's removal ends the credentials on its binding before anything else
  goes (`test/cluster/session_credentials_test.exs`). The governance plane's account may ask OpenBao
  for a credential; nothing in EHOS does yet, and no client can reach an instance with one.
- How OpenBao is given `ehos_sessions`'s password, and given it again when it loses the
  connection, is built as [D-167](../../adr/0167-the-operator-keeps-each-instance-s-managing-role-password-in-openbao-before-it-makes-the-role-and-writes-openbao-s-connection-again-from-it-never-changing-it.md) says: the operator keeps the password in OpenBao
  before it makes the role, and the role's password never changes. Until an installation upgraded
  from an earlier version has its administrator's step, OpenBao holds no connection there.

[D-171](../../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md), proposed, would make a session's role the way its binding's roles are
made, with no managing role on an instance and no part for OpenBao.

The owner's and the runtime role's passwords are written only into the application's own namespace
([resources and schemas](resources-and-schemas.md)). The way a person reaches the data today is the
cluster's own access, outside the product, and nothing EHOS keeps records it
([`ehosctl` and its two planes](../platform/ehosctl-planes.md)).

## Where the detail is

The record, and [the plan that builds it](../../plans/stage-14-reaching-an-applications-data-through-ehos.md).

Part of [Operation](../operation.md).
