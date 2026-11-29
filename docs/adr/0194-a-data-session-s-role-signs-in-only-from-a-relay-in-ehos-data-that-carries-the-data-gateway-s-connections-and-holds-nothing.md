---
status: accepted
date: 2026-11-23
decision-makers: [Emil]
consulted: []
---

# D-194 · A data session's role signs in only from a relay in `ehos-data` that carries the data gateway's connections and holds nothing

## Context and problem statement

A person's data session gets a PostgreSQL role of its own, `ehos_s_` and 20 characters
([D-171](0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md)),
and reaches its instance through the data gateway
([D-149](0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md)),
which checks each tunnel at the governance plane every fifteen seconds. Each instance's `pg_hba`
ends with `hostssl apps all all scram-sha-256`, and the network admits to an instance every
environment namespace bound to it (`ehos-data-from-environments`). So a session's role signs in
from any pod of an application bound to the same instance too, outside the gateway and its checks.
[#1686](https://github.com/EmpoweredHouse/eh-os/issues/1686) ends such a session within one pass
of the data watch, about ten seconds, once its person loses the right; a connection opened while
the person still holds the right is not checked at all.
[#1707](https://github.com/EmpoweredHouse/eh-os/issues/1707) asks for `pg_hba` to admit a
session's role from the gateway alone, as D-171 does for `ehos_keeper`.

D-171 admits `ehos_keeper` by `${podselector:keeper}`, which CloudNativePG fills with the
addresses of the pods a `podSelectorRef` selects. CloudNativePG 1.30.1 selects pods in the
`Cluster`'s namespace alone (`pkg/reconciler/podselector/reconciler.go` lists with
`client.InNamespace(cluster.Namespace)`). The instances run in `ehos-data`; the gateway runs in
`ehos-system`, and ends the clients' TLS with a certificate from the gateway CA, which `ehosctl`
keeps from a person's first login
([D-181](0181-the-data-gateway-s-certificate-comes-from-a-ca-the-chart-makes-which-ehosctl-keeps-from-its-first-login-as-it-keeps-the-data-ca.md)).
cert-manager's CA `Issuer` reads its key from its own namespace, and the same CA certifies the
governance plane's internal listener in `ehos-system`. So the gateway cannot simply move to
`ehos-data`.

## Decision drivers

- A session's role signs in only by the way the governance plane checks, whatever the network
  admits.
- What `ehosctl` keeps stays good: no person trusts a new key because of this change.
- No part in `ehos-data` holds a key or a token it does not need.
- A rule that names session roles fails closed: a missing object cannot widen it.
- One writer for each object: the chart writes each `Cluster` and its `pg_hba`.

## Considered options

1. **A relay in `ehos-data`.** A new role of EHOS's image, the data relay, runs in `ehos-data`
   with no token and no Secret. The gateway connects to it instead of to the instance, and names
   the instance in one line; the relay admits only the instances the chart lists, connects, and
   copies the bytes each way. `pg_hba` admits a session's role from `${podselector:relay}` alone.
2. **The gateway moves to `ehos-data`, with a copy of the gateway CA's key there.** An `Issuer` in
   `ehos-data` issues the gateway's certificate; the internal listener's stays in `ehos-system`.
3. **The gateway moves to `ehos-data`, with a new gateway CA.** Every person trusts the new key in
   `ehosctl` by its fingerprint, as D-181's renewal of a lost key asks; the internal listener gets a
   CA of its own.
4. **The operator writes the gateway's addresses into each `Cluster`'s `pg_hba`.** It watches the
   gateway's pods in `ehos-system` and patches the `Cluster`.
5. **No change.** The threat model names the risk that is left after #1686.

Separately, how `pg_hba` names a session's role:

- **a group role** every session's role is a member of (`+ehos_session_roles`), as #1707 proposed;
- **the pattern of its name**, `/^ehos_s_[a-z0-9]{20}$`, which PostgreSQL 16 and later read as a
  regular expression in the user field.

## Decision outcome

Chosen option: **"A relay in `ehos-data`"**, with session roles named by **the pattern of their
name**, because it is the only option that holds a session's role to the gateway's way without
moving a key, changing what `ehosctl` keeps, or giving a part a second writer's right; and the
pattern fails closed where a group fails open.

- **What it is.** EHOS's image started with `EHOS_ROLE=relay`: a Deployment in `ehos-data` that
  the chart writes when it writes the gateway. Its service account's token is not mounted, it
  mounts no Secret, and it holds no TLS: between the client and the instance it sees TLS records
  alone, so it reads nothing of a session (D-149's channel binding and kept data CA hold through
  it).
- **What it does.** It listens on 5433. A connection sends one line, `<host>:<port>` and a line
  feed, within five seconds and 256 bytes. The relay connects only to a host it lists (each
  instance's read-write Service, `<instance>-rw.<data namespace>.svc`, from the chart) on 5432,
  answers one zero byte once connected, and from then copies the bytes each way. Anything else, it
  closes without an answer.
- **The gateway.** It connects to the relay's Service instead of the instance, sends the line, and
  waits for the zero byte as it waited for the instance's connection. What it reports to a client
  does not change.
- **The network.** The relay's pods admit the gateway's pods alone, on 5433, and reach the
  instances' pods on 5432, and DNS, and not the API server. No other pod of `ehos-data` reaches
  them. The instances admit the relay's pods on 5432; they no longer admit the gateway's.
- **Ready once admitted.** A new relay pod is ready only once each instance that answers asks it
  for a password as a session's role (`ehos_s_` and 20 zeros) instead of refusing it by `pg_hba`:
  its startup probe asks, and closes before it answers. So it takes no connection before
  CloudNativePG has written its address.
- **`pg_hba`.** Before the catch-all:
  `hostssl apps "/^ehos_s_[a-z0-9]{20}$" ${podselector:relay} scram-sha-256` and
  `host all "/^ehos_s_[a-z0-9]{20}$" all reject`. With no relay pod running, CloudNativePG leaves
  the first line out and the second holds. PostgreSQL 18 (`src/backend/libpq/hba.c`,
  `check_role()`) compiles a user token that starts with `/` as a regular expression, quoted or
  not; CloudNativePG's expansion of `${...}` (`pkg/postgres/hba/hba.go`) does not match the
  pattern.

### Consequences

- Good, because a session's role signs in only through the gateway, which checks it every fifteen
  seconds, and a connection from an application's pod is refused at `pg_hba`, before a password
  is asked.
- Good, because the relay holds nothing that opens the data: no password passes it in the clear,
  no token, no key. Taking it over gives what taking over the network between the gateway and the
  instance gives.
- Good, because what `ehosctl` keeps, the gateway CA and its admission (D-181, D-186), and the
  internal listener do not change.
- Good, because the pattern needs no group role, no change to a session's role and none to the
  admission policy that holds it to one group (D-171): a session's role is named by a pattern
  that no binding's role or group matches (`Ehos.Cluster.session_role/0`). A group that is missing
  would let every session's role fall through to the catch-all (`is_member()` answers "no").
- Bad, because it is one more part to run, and one more hop for each connection. Mitigation: the
  hop is inside the cluster; the relay has two replicas and holds as many connections as the
  gateway's pods together.
- Bad, because `pg_hba` admits by pod address, which CloudNativePG updates as pods come and go.
  It leaves out a pod once it is stopping (`pkg/reconciler/podselector/reconciler.go` skips a pod
  with a deletion timestamp), but until the instance reloads, a pod of another namespace given the
  same address passes `pg_hba`; it still needs the session's password, which only the person's
  client knows (D-171).
- Bad, because a test's client that signs in as a session's role from `ehos-data` must stand in for
  the relay: it carries the relay's labels and is never ready, so the relay's Service does not send
  it the gateway's connections.
- Bad, because a tunnel open while the relay is replaced closes, as one open while the gateway is
  replaced does; `ehosctl` reports it.
- Neutral: a database outside the installation (D-170) has its own `pg_hba`, which EHOS does not
  write, and no session is opened there. If one is, its administrator holds session roles to the
  relay's way.

### Confirmation

- The cluster test of the data gateway: a session's role signs in through the gateway; from a pod
  in an environment namespace bound to the instance, the same role is refused by `pg_hba`
  (`invalid_authorization_specification`) while another role reaches the password check.
- The cluster test of the gateway's network: the gateway reaches the relay and no instance, and the
  relay reaches the instances and not the API server.
- Chart tests: the instance's `pg_hba` lines and their order, the relay's `podSelectorRef`, the
  relay's Deployment holds no token and no Secret, and the network rules above.
- Unit tests: the relay admits only a listed host on 5432, answers the zero byte, copies bytes each
  way, and closes on a header that is late, long or unlisted; the gateway sends the line and
  waits for the byte; the startup probe counts an instance refusing by `pg_hba` and no other
  answer.

## Pros and cons of the options

### A relay in `ehos-data`

- Good, because nothing that is kept or pinned moves.
- Bad, because one more part and one more hop.

### The gateway moves, with a copy of its CA's key

- Good, because no new part.
- Bad, because the gateway CA's key is kept in two namespaces, and in `ehos-data`, which D-149 keeps
  apart from the gateway, beside the instances' keys.
- Bad, because a copy made by the chart (`lookup`) runs once and goes stale on a renewal of the
  key; D-181's admission of the CA's issuance doubles.

### The gateway moves, with a new CA

- Good, because no key is copied.
- Bad, because every person trusts a new key by its fingerprint, and the internal listener needs a
  CA of its own.

### The operator writes the gateway's addresses

- Good, because no part moves and none is added.
- Bad, because the chart and the operator write the same `Cluster`, and the operator needs patch on
  `Cluster`s, which its admission policy must then bound to these lines.
- Bad, because the addresses lag the gateway's pods by the operator's watch and CloudNativePG's
  reload, both.

### No change

- Good, because no work.
- Bad, because a session's role signs in from an application's pod for the life of the session,
  unchecked.

### A group role

- Good, because a role is named by what it is a member of, not by its name.
- Bad, because a missing group fails open, every session's role needs a second group, and D-171's
  admission of exactly one group changes.

### The pattern of the name

- Good, because it fails closed and changes no role.
- Bad, because it depends on the name: a session's role named otherwise would not be held. The
  admission policy holds every session's role to the pattern (D-171).

## More information

Decided under [#1707](https://github.com/EmpoweredHouse/eh-os/issues/1707), which holds the
findings from CloudNativePG v1.30.1's and PostgreSQL `REL_18_6`'s source. Amends D-149 (the
gateway reaches the instances through the relay) and D-171 (`pg_hba` holds a session's role to the
relay's pods).

Revisit when CloudNativePG's `podSelectorRefs` select pods in another namespace, which would let
the gateway's pods be named without the relay.
