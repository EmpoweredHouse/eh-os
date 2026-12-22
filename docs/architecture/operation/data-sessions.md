# Reaching an application's data

<!-- generated: concept data-sessions -->

**Maturity:** [Built](../../evidence/stage-14.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-116](../../adr/0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md), [D-149](../../adr/0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md), [D-170](../../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md), [D-171](../../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md), [D-177](../../adr/0177-a-session-opened-alone-signs-in-within-2-seconds-and-50-opened-together-within-30-seconds-while-cloudnativepg-makes-their-roles.md), [D-178](../../adr/0178-the-keeper-reaches-every-pod-of-an-instance-through-a-headless-service-the-chart-writes-beside-each-cluster.md), [D-179](../../adr/0179-ehosctl-reaches-the-data-gateway-at-data-host-with-one-websocket-per-connection-proving-its-session-with-a-self-signed-p-256-certificate-for-the-key-it-sent.md), [D-180](../../adr/0180-the-data-tunnel-s-wire-is-one-package-in-ehos-tools-ehos-tunnel-that-the-data-gateway-eh-os-s-tests-and-ehosctl-share.md), [D-181](../../adr/0181-the-data-gateway-s-certificate-comes-from-a-ca-the-chart-makes-which-ehosctl-keeps-from-its-first-login-as-it-keeps-the-data-ca.md), [D-186](../../adr/0186-the-gateway-ca-s-admission-reads-the-gateway-s-host-from-a-configmap-the-chart-writes-so-that-a-move-to-another-host-is-admitted-in-one-upgrade.md), [D-191](../../adr/0191-a-data-session-calls-no-routine-of-its-schema-so-a-statement-that-makes-postgresql-call-one-for-it-is-refused.md), [D-193](../../adr/0193-a-person-s-refusals-at-a-data-session-are-recorded-up-to-60-a-minute-as-d-169-bounds-them-a-missing-capability-counted-apart-from-a-refusal-in-a-decision.md), [D-194](../../adr/0194-a-data-session-s-role-signs-in-only-from-a-relay-in-ehos-data-that-carries-the-data-gateway-s-connections-and-holds-nothing.md), [D-195](../../adr/0195-a-refused-tunnel-to-a-data-session-is-recorded-up-to-60-a-minute-for-each-session-and-an-id-that-names-no-session-as-d-193-records-a-name-that-is-not.md), [D-203](../../adr/0203-a-binding-that-reaches-a-production-environment-s-data-ends-on-its-own-and-is-given-for-a-reason-and-a-second-person-s-approval-waits-for-an-installation-that-asks-for-it.md)

<!-- /generated -->

A person who needs to look at the rows behind a bug asks EHOS for a **data session**: a
time-limited way into one application's database in one environment
([D-116](../../adr/0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md)).
EHOS decides it from the person's role bindings, and records its opening and its end. A person's
refusal to open, read or end a session is a row up to 60 a minute of each kind for each action
and person on each node, a session id that names no session included. Someone who may open or
manage a session nowhere gets one refused row whatever a name or an id names, so their own
activity does not say what exists. A session's own person still reads and ends it. A tunnel refused for a
session that exists is a row up to 60 a minute of each kind for each session on each node: one
with another key as nobody's, and also up to 60 a minute for each gateway replica on each node,
any other as
the session's person's
([D-169](../../adr/0169-a-person-s-refusals-at-secrets-and-at-an-environment-template-s-role-entries-and-people-agreement-are-recorded-up-to-60-a-minute-a-missing-capability-counted-apart-from-a-refusal-in-a-decision.md),
[D-193](../../adr/0193-a-person-s-refusals-at-a-data-session-are-recorded-up-to-60-a-minute-as-d-169-bounds-them-a-missing-capability-counted-apart-from-a-refusal-in-a-decision.md),
[D-195](../../adr/0195-a-refused-tunnel-to-a-data-session-is-recorded-up-to-60-a-minute-for-each-session-and-an-id-that-names-no-session-as-d-193-records-a-name-that-is-not.md)).

A data session is for the instances EHOS runs. On a
[database outside the installation](resources-and-schemas.md#a-database-outside-the-installation)
EHOS opens none: every guard on this page rests on what EHOS holds only on its own instances. A
person reaches such a database by its provider's means, which EHOS neither decides nor records.
The governance plane refuses a session there, and the operator ends one written for such a binding
without making a role or reading the data's namespace
([D-170](../../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md)).

An instance the chart no longer lists stays, with the rules for sign-in that its last listing
wrote, and the data relay no longer reaches it. On an instance taken out before the relay, those
rules admit a session's role from any pod bound there. So the governance plane refuses a session
there too, recorded, and ends a session open there, as revoked, at the next pass of its watch
([#1817](https://github.com/EmpoweredHouse/eh-os/issues/1817)). The keeper ends a connection open
there, as on a listed instance, while the instance's Cluster and its headless Service are kept:
each upgrade of the chart gives the keeper those instances after the listed ones
([#1604](https://github.com/EmpoweredHouse/eh-os/issues/1604)). A chart rendered without the
cluster cannot find them, and its keeper reaches the listed instances only. The chart gives the
operator its rights on the database roles of the data's namespace also when it lists no instance
at all, so the operator ends a session's role there as on a listed instance
([#1820](https://github.com/EmpoweredHouse/eh-os/issues/1820), `deploy/charts/ehos/tests/data_test.yaml`).

## A session's own role

- Each database session gets a role of its own on the instance, so the instance's log leads to
  one session and EHOS's record to its person. It is made as its resource binding's roles are
  made, a member of a read or a write group role of its schema, and holds no privilege of its
  own ([D-171](../../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md)). The application's own roles are never handed out.
- The person's client makes the session's password, and no part of EHOS is sent it: EHOS holds
  only what verifies it.
- A session reads the schema. It writes rows only where a role binding for that one environment
  grants it. It cannot change the schema's structure or call a routine of the schema.
- PostgreSQL checks a routine as the session's role when it calls one for the session. So a
  session is refused a statement whose default, check, generated column, index, view or
  row-level security policy calls a routine of the schema, or whose trigger's invoker function
  calls another ([D-191](../../adr/0191-a-data-session-calls-no-routine-of-its-schema-so-a-statement-that-makes-postgresql-call-one-for-it-is-refused.md)).
- PostgreSQL does not check a trigger's function when the trigger fires. So a session's write
  runs the application's trigger functions and rules, and a `SECURITY DEFINER` one, a foreign
  key's action or a rule runs as the schema's owner
  ([D-191](../../adr/0191-a-data-session-calls-no-routine-of-its-schema-so-a-statement-that-makes-postgresql-call-one-for-it-is-refused.md)).
- A session lasts an hour unless the person asks otherwise, eight at most. When it ends, by expiry,
  by its client, by someone ending it or by the person losing the right, its role loses its
  sign-in and its group, its connections are ended and it is dropped. A keeper, a part of EHOS
  beside the instances, ends the connections at a session's time with the governance plane and
  the operator stopped. Taking the role's group and dropping it, and every other end, need them
  and CloudNativePG's operator, which applies a role's end.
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
client that enforces channel binding. The gateway reaches each instance through a data relay
beside the instances, and an instance admits a session's role from the relay's pods alone, so a
session's role signs in only through the gateway's checks. One exception is below: a pod that gets
the address of a stopped relay pod, until the instance reloads its rules
([D-194](../../adr/0194-a-data-session-s-role-signs-in-only-from-a-relay-in-ehos-data-that-carries-the-data-gateway-s-connections-and-holds-nothing.md)). The relay holds no token, key or password, and copies the client's
TLS with the instance. The gateway answers at a name of its own beside the
console's, with a certificate from a CA of the installation's own, which `ehosctl` keeps from a
person's first login as it keeps the data CA ([D-181](../../adr/0181-the-data-gateway-s-certificate-comes-from-a-ca-the-chart-makes-which-ehosctl-keeps-from-its-first-login-as-it-keeps-the-data-ca.md)). Admission lets that CA issue the gateway's certificate, for the name in a ConfigMap the chart writes, which starts with `data.`, and the internal listener's, and nothing else, so a move to another host changes the name in one upgrade (`deploy/charts/ehos/templates/gateway.yaml`, `deploy/charts/ehos/tests/gateway_test.yaml`, [D-186](../../adr/0186-the-gateway-ca-s-admission-reads-the-gateway-s-host-from-a-configmap-the-chart-writes-so-that-a-move-to-another-host-is-admitted-in-one-upgrade.md)); a client reaches it with one WebSocket per connection,
proving its session in TLS with the key it sent when the session opened
([D-179](../../adr/0179-ehosctl-reaches-the-data-gateway-at-data-host-with-one-websocket-per-connection-proving-its-session-with-a-self-signed-p-256-certificate-for-the-key-it-sent.md)). The client's side of that wire is one package, which the gateway and EHOS's
tests share with `ehosctl` ([D-180](../../adr/0180-the-data-tunnel-s-wire-is-one-package-in-ehos-tools-ehos-tunnel-that-the-data-gateway-eh-os-s-tests-and-ehosctl-share.md)). A production environment's data is reached only by someone
bound there by name to `ehos.data_reader` or `ehos.data_writer`, which a holder of `ehos.administrator` may do for
themselves (a holder of `ehos.application_administrator` only to read), with a role binding that ends on its own
and is given for a reason; a session never outlives the latest end, at its opening, of the role
bindings it holds from. A second person's approval is an option no installation has yet
([D-203](../../adr/0203-a-binding-that-reaches-a-production-environment-s-data-ends-on-its-own-and-is-given-for-a-reason-and-a-second-person-s-approval-waits-for-an-installation-that-asks-for-it.md)). `ehosctl` keeps the data CA from a
person's first login on a machine, so a later false one is refused; a session's role never takes
the connections kept for the applications; and a deployment ends every open database session on
its application × environment before it runs. Port sessions, which D-116 also decided, wait for a
decision of their own ([#1070](https://github.com/EmpoweredHouse/eh-os/issues/1070)).

## What it does not protect against

- **A compromised governance plane** can mint a session on any schema, and hand a client a false
  certificate authority to read its session. With the data CA kept by `ehosctl`, it can do so only
  at a person's first login on a machine, but can still point a session at another
  instance. It holds no session's password. It already reaches every application's data
  ([D-115](../../adr/0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)).
- **A compromised operator** can make a session's role on any schema of an instance, with a
  password of its own, make it again at its end without limit, and take a live session over, so
  the instance's log names that session's person. It gains no data: it already reads every
  application's database password ([the operator](operator-and-cluster-objects.md)).
- **The keeper's role** can end any connection on an instance but a superuser's, the
  applications' and replication's too. It holds no privilege on a schema. While it drops what an
  ended session's role owns, it is a member of that role, which holds nothing by then; a
  compromised operator
  can make it a member of a session's role that has not ended, and whoever then holds the
  keeper's certificate holds that session's group.
- **What verifies a session's password** is in EHOS's database until the session ends, and in
  the cluster until its role is dropped. A client that is not `ehosctl` may have made it from a weak password, which whoever
  reads them can guess.
- **Opening a session, and ending one early,** need the operator and CloudNativePG's operator
  running. A session ended early keeps its role until they have acted, and its tunnel closes
  first.
- **A session waits for CloudNativePG to make its role.** One opened alone signs in within 2
  seconds, and each of 50 opened together within 30 seconds
  ([D-177](../../adr/0177-a-session-opened-alone-signs-in-within-2-seconds-and-50-opened-together-within-30-seconds-while-cloudnativepg-makes-their-roles.md)).
- **A connection that took its group on, an open cursor and an open transaction** keep what they
  had after a session's end, until the keeper ends the connection. With the keeper stopped, or not
  reaching an instance (an instance taken out of the list of a chart rendered without the
  cluster, its own stale connections, an IPv6-only cluster:
  [#1604](https://github.com/EmpoweredHouse/eh-os/issues/1604),
  [#1601](https://github.com/EmpoweredHouse/eh-os/issues/1601)), a connection stays open after its
  session's end, and the gateway's tunnel closes first.
- **A tunnel refused before EHOS knows its session leaves no record**: one whose session id names
  no session, and one the gateway refuses before it asks the governance plane, such as an address
  past its bound. Nor does a tunnel the gateway closes itself, such as for a frame past 1 MiB ([D-195](../../adr/0195-a-refused-tunnel-to-a-data-session-is-recorded-up-to-60-a-minute-for-each-session-and-an-id-that-names-no-session-as-d-193-records-a-name-that-is-not.md)).
- **What a session made as its group**, a large object or a default privilege, belongs to the
  group and stays after the session; the next session of that level can use it. A session can
  fill an instance's storage with large objects until it ends.
- **A compromised data gateway** reaches every instance's PostgreSQL port through the data relay,
  as does a compromised relay: either can deny an instance
  with connections that never sign in, unseen until the instances' inventory
  ([#1071](https://github.com/EmpoweredHouse/eh-os/issues/1071)), and with an instance's key it
  reads every session to that instance, and a `db tunnel` session to another whose client does not
  enforce channel binding.
- **An instance admits a session's role by the address of a relay pod**, which CloudNativePG
  writes as the pods come and go. It drops a pod's address once the pod is stopping; until the
  instance reloads, another pod given that address passes the instance's rule, and it still needs
  the session's password ([D-194](../../adr/0194-a-data-session-s-role-signs-in-only-from-a-relay-in-ehos-data-that-carries-the-data-gateway-s-connections-and-holds-nothing.md)).
- **A database outside the installation** has rules of its own, which EHOS does not write. EHOS
  opens no session there, and its administrator holds a session's role to the relay if one is.
- **A role binding to production's data, shortened or removed just before the governance plane
  stops,** leaves an open session to the end it had. Only the governance plane shortens or
  removes a role binding. Its watch moves an open session's end at its next pass, in about 10
  seconds. The keeper ends the connections at the moved end only once the operator has written it
  and CloudNativePG has applied it. Until then, a gateway cut off from the governance plane keeps
  its tunnels to the end it was given.
- **The same just before the operator or CloudNativePG stops** leaves the session's role with the
  end it had in the database. The gateway still closes the session's tunnels at the moved end and
  opens no new one, and only the gateway reaches the data relay.
- **A session outlives its role binding only with a part compromised.** While the keeper reaches
  its instance, neither a session's role nor its connections outlive the end its role binding had
  when the session opened. A compromised governance plane or operator can make a session whose
  role ends up to `dataAccess.maxSessionTtl` after it is made, whatever the role binding says
  ([the governance plane's trust boundary](../cross-cutting/governance-plane-trust.md)).
- **One person still gives themselves production's data.** An installation's administrator binds
  either data role to themselves, and an application's administrator `ehos.data_reader`. Nobody
  checks the reason. A second person's approval is not built until an installation asks for it.
- **A session holds what its person chooses to** until something ends it: it can keep a transaction
  open and hold locks, which a deployment ends before it runs.

## What runs today

A person opens a session with `ehosctl db connect`, which starts `psql` on it, or `db tunnel`,
which serves it at a local port for another client ([`docs/ehosctl.md`](../../ehosctl.md)). Both
run as a person does in `test/cluster/data_sessions_closing_test.exs`, with the released
`ehosctl` ([the evidence](../../evidence/stage-14.md)). EHOS's answer names the
application's schema, and `db connect` sets it as the search path
([#1656](https://github.com/EmpoweredHouse/eh-os/issues/1656)).

The data gateway carries a session's connections
(`deploy/charts/ehos/templates/gateway.yaml`, `Ehos.Gateway`). It answers at its own address on
the HTTPS entry point, with a certificate from the gateway CA, and refuses a TLS handshake without a
client certificate. For each connection it asks the governance plane's internal listener for the
session with the fingerprint of the client's key, and connects only to the instance named in the
answer. The listener takes the gateway by its projected token, as the API server reviews it, and
runs on a database pool of its own (`EhosWeb.Internal`). It also admits the service account of the
MCP server, to that server's own calls only, never the gateway's
([reaching applications from an AI assistant](../authority/assistants.md)). Every 15 seconds the gateway reports its
tunnels there; a tunnel of a session that ended, expired or whose person lost the right closes, and
that last session ends as `revoked`. When an instance ends a tunnel's connection, the gateway
reports within about a second instead of after up to 15 seconds, so the client is told the end reason of a
session that ended (`Ehos.Gateway.Checker`). Each pass of the watch below, every 10 seconds, also ends as
`revoked` every open session whose person lost the right, with or without a tunnel
(`Ehos.DataAccess.revoke_unheld/1`). A session has at most three tunnels through every gateway pod
together. While the governance plane does not answer, open tunnels stay to the session's end and
new ones are refused (`test/ehos/gateway_test.exs`, `test/cluster/data_gateway_test.exs`). Network
rules let only the ingress controller reach the gateway, only the gateway reach the internal
listener, and the gateway reach nothing but DNS, that listener and the data relay
(`test/cluster/data_gateway_network_test.exs`).

The data relay runs in the data's namespace beside the keeper, with no access to the cluster's
API and no Secret (`deploy/charts/ehos/templates/relay.yaml`, `Ehos.Relay`). The gateway names
the session's instance to it in one line; the relay connects only to an instance the chart lists,
and from then copies the bytes each way. A new relay pod is ready only once the instances that
answer admit its address (`Ehos.Relay.Admission`). Only the gateway's pods reach the relay, and
the relay reaches nothing but DNS and the instances' PostgreSQL (`deploy/charts/ehos/tests/relay_test.yaml`,
`test/cluster/data_gateway_network_test.exs`). Each instance admits a session's role, by its
name's pattern, from the relay's pods and refuses it from anywhere else, before it asks for a
password: from a pod of an application bound to the instance, it is refused
(`deploy/charts/ehos/templates/data.yaml`, `test/cluster/data_gateway_test.exs`).

EHOS's API opens, lists and ends a session ([`docs/ehosctl.md`](../../ehosctl.md)), and the
console lists and ends one through the same decisions (`Ehos.DataAccess.open_sessions/3`,
`end_session/2`). The
governance plane decides it in the order the record gives and records it under one lock; outside
the lock it writes the session's object and waits, through one watch per server, until the
operator says the role is applied, and ends the session when that does not come in time or
the cluster does not take its object
(`Ehos.DataAccess`, `test/ehos/data_access_test.exs`). In a production environment only a role
binding there of `ehos.data_reader` or `ehos.data_writer` whose end has not passed opens one
(`Ehos.Authority.allowed_by_name?/3`). A session there ends ten seconds before the latest end of
the role bindings it holds from, and is refused as `binding_ends` when less than a minute would be
left (`Ehos.DataAccess.open/5`); each pass of the watch moves an open session's end, and its
object's, earlier when such a role binding is shortened. Once the operator has written that end and
CloudNativePG has applied it, the keeper ends its connections at that end with the governance
plane stopped (`revoke_unheld/1`, point 9 of
`test/cluster/data_sessions_closing_test.exs`). The console's data pages and `ehosctl` say when a
role binding ends a session. An instance's sessions, each counted at its role's three connections,
stay within its share; the instance can still refuse a sign-in when its applications hold every
other connection, since the share is a limit and no reservation ([#1606](https://github.com/EmpoweredHouse/eh-os/issues/1606)). Ending a session moves
its object's end to now; the governance plane deletes the object once the role is dropped. A
session alone signs in within 2 seconds of its request, and each of 50 together within 30
(`test/cluster/data_session_test.exs`).

A deployment comes first. Its decision ends the open sessions on its application × environment,
recorded, under the lock that opening one takes. Before its new workload is applied, the
operator ends every session's role on the binding, also one written after the decision, waits
until each has lost its sign-in and group and is being dropped, and gives the keeper time to end
their connections from the latest of those; a session asked for
while the new workload rolls out is refused, and a rotation of a secret, which rolls the workload
out again, ends them too (`Ehos.DataAccess.end_for_deployment/4`,
`Ehos.Operator.DeploymentController.SessionsFirst`). A session whose end cannot be applied holds
the rollout, which says so in its status.

A session's role is made from that object. The governance plane writes it only with an end within
the installation's ceiling and no mark of the operator's, and changes only its end
(`templates/governance-admission.yaml`, `test/cluster/session_role_test.exs`). The object's schema
refuses a value that is not, whole, a verifier, and any change but an earlier end. From it the
operator writes, on the instance its deployment's binding names, the role's verifier, keeps the
version the cluster gave that copy in the session's status, and then writes the role: it signs in
until the session's end, within three connections, as a member of one group of the schema, and is
dropped with its object. An end moved earlier while the session lives moves the role's end with it.
At the end, when the object is deleted, when the deployment goes, or when the version of the
verifier's copy that CloudNativePG applies is not the one the operator wrote, the operator takes the
role's sign-in and group first, then drops it; a role whose session is gone is ended the same way,
and a role deleted after it was applied ends its session and is never made again. Admission admits a
session's role only in that shape, an earlier end and that end, its lifetime bounded by the
installation's ceiling from its creation, and its deletion only once ended
(`deploy/charts/ehos/templates/operator-admission.yaml`, `test/cluster/session_role_test.exs`).
After the end a new sign-in is refused, and a new statement over a connection still open has no
privilege through the group.

The keeper runs in the data's namespace, with no access to the cluster's API and no port
(`deploy/charts/ehos/templates/keeper.yaml`). It reaches every pod of each instance through a
headless Service the chart writes beside the instance
([D-178](../../adr/0178-the-keeper-reaches-every-pod-of-an-instance-through-a-headless-service-the-chart-writes-beside-each-cluster.md)),
also beside an instance taken out of the list, which keeps its Service with its Cluster. It pulls
EHOS's image with the copy of the pull credential that the installer writes in the data's
namespace before the chart; the operator writes none there. Every few seconds, on the primary and on each standby, it ends each connection
of a session's role past its end or without its sign-in, and each connection whose role is gone,
also with the governance plane, the operator and OpenBao stopped
(`test/cluster/keeper_test.exs`). It signs in as its own database role, with a client certificate
CloudNativePG issues and no password; the instance admits that role from the keeper's pods alone,
and admission admits the role only in that shape, with its two predefined roles and nothing on a
schema ([D-171](../../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md)). When an ended session's role owns something, so CloudNativePG cannot drop
it, the operator lends that role to the keeper's role, one at a time, and the keeper drops what it
owns; then CloudNativePG drops it. With the keeper stopped, a connection that took its group on,
an open cursor and an open transaction keep what they had, also after the role is dropped, until
the keeper runs again.

Each resource binding has its two group roles, the read group and the write group, with their
rights on its schema ([resources and schemas](resources-and-schemas.md)). The operator writes them
with no sign-in, no password and no membership, and the cluster's admission policy refuses it any
other shape; no role but a session's is a member of a group
(`test/cluster/operator_data_access_test.exs`). A role made a member reads the schema, and
through the write group writes its rows. It cannot make a table or a temporary table, read another
application's schema, or call a routine the migrations made (`test/cluster/binding_test.exs`).
Neither group can call a routine, so PostgreSQL refuses a write session an insert that leaves a
column to a default that calls one, and either session a view that calls one
(`test/ehos/operator/grants_test.exs`). The session can give the column a value instead, or read
the tables under the view.

What is built of an earlier design, which [D-171](../../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md) takes back
([the plan](../../plans/stage-14-reaching-an-applications-data-through-ehos.md)):

- OpenBao has no database engine, and no way to an instance.
- The managing role `ehos_sessions`, which EHOS 0.24.0 to 0.28.0 made on each instance with a
  binding, is disarmed on every instance: the operator writes its object with no sign-in, no right
  to make roles, no membership and no password, and CloudNativePG applies it. Each binding's grants
  take back what the role holds on its schema; once every binding on the instance has run them,
  the operator deletes the object, and CloudNativePG drops the role. A schema kept from a removed
  deployment keeps the role there, disarmed, until the installation administrator runs the
  statement the guide gives ([D-171](../../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md), `test/cluster/sessions_role_test.exs`).
- The grants take the schema's routines from every role but the runtime role and the owner.
- Each instance keeps connections for its applications, times a sign-in out after five seconds,
  logs each sign-in with its role and prepares no transaction (D-149).

The owner's and the runtime role's passwords are written only into the application's own namespace
([resources and schemas](resources-and-schemas.md)). The cluster's own access still reaches every
database, outside the product, and nothing EHOS keeps records it
([`ehosctl` and its two planes](../platform/ehosctl-planes.md)).

## Where the detail is

The record, [the plan that built it](../../plans/stage-14-reaching-an-applications-data-through-ehos.md)
and [its evidence](../../evidence/stage-14.md).

Part of [Operation](../operation.md).
