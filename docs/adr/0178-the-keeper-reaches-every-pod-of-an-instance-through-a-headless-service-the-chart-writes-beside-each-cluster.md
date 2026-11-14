---
status: accepted
date: 2026-11-14
decision-makers: [Emil]
consulted: [D-171, D-59, "#1538", "#1573", "#1600", CloudNativePG 1.30.1's Services, Kubernetes headless Services]
---

# D-178 · The keeper reaches every pod of an instance through a headless Service the chart writes beside each `Cluster`

Amends
[D-171](0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md)
("Decision outcome", "The keeper": how it finds every pod of a managed instance; "More
information": the item "how the keeper reaches every pod of an instance with more than one").

## Context and problem statement

D-171 has the keeper sign in "on every pod of each managed instance" as `ehos_keeper`, with "no
access to the cluster's API", and end there each backend of a session's role past its end. A
backend lives on one pod: a session's client that connected to a standby has its backend there,
and only a connection to that pod sees it in `pg_stat_activity` and can end it.

The spike [#1573](https://github.com/EmpoweredHouse/eh-os/pull/1573) measured what CloudNativePG
1.30.1 gives a client with no access to the API
([its results](https://github.com/EmpoweredHouse/eh-os/issues/1538#issuecomment-6862151288),
question 4):

- three Services per instance, `-rw` (the primary), `-ro` (the standbys) and `-r` (every pod),
  each a ClusterIP Service that balances; no headless Service, and no DNS name per pod. `-any`,
  with `CREATE_ANY_SERVICE`, is also a ClusterIP Service.
- a keeper connected through `-rw` counted 0 backends of a session on the standby, and
  `pg_terminate_backend` of its pid answered `f`; through `-ro` it saw it and ended it.

With more than one standby, `-ro` reaches one of them per connection. So the keeper as D-171
wrote it cannot end a session's connection on a standby. Step 3d
([#1600](https://github.com/EmpoweredHouse/eh-os/issues/1600)) builds the keeper and has to choose.

## Decision drivers

1. Every backend of a session, on every pod of an instance, is ended at its time (D-171, driver 3).
2. The keeper keeps no access to the cluster's API and no privilege beyond D-171's two predefined
   roles.
3. A pod that joins an instance is reached without a change by hand.
4. The server's certificate is verified, as every connection to an instance is (D-59).
5. Standard mechanisms, which CloudNativePG and Kubernetes keep working, over ones of EHOS's own.

## Considered options

1. **A headless Service per instance, which the chart writes.**
2. **The same Service, made by CloudNativePG** through `spec.managed.services.additional` on the
   `Cluster`.
3. **The standbys read from the primary**, in `pg_stat_replication`.
4. **`-r`, until every pod has answered**, told apart by `inet_server_addr()`.
5. **Read access to `EndpointSlice`s in `ehos-data`** for the keeper.
6. **A keeper beside PostgreSQL in each instance's pod**, through CloudNativePG's plugin interface.

## Decision outcome

Chosen option: **"A headless Service per instance, which the chart writes"**, because it reaches
every pod with DNS alone, adds no privilege and no token, and is an object the chart already writes
the like of beside each `Cluster`.

- For each instance in `dataResources.postgres`, the chart writes the Service
  `ehos-pods-<instance>` in `ehos-data`: `clusterIP: None`, `publishNotReadyAddresses: true`, and
  the selector of the instance's pods (`cnpg.io/cluster: <instance>`,
  `cnpg.io/podRole: instance`). It is kept as the `Cluster` is. A name that starts with `ehos-`
  is never an instance's (the chart refuses one), so it never meets one of CloudNativePG's.
- On each sweep the keeper resolves that name, opens a connection to each address it has none to,
  and closes the connection to an address that is gone. It connects by address and verifies the
  server's certificate against the name `<instance>-r`, which every instance's certificate holds
  (`data-ca.yaml`).
- `publishNotReadyAddresses` keeps a pod that is not ready, such as one being promoted, in the
  answer, so its sessions' backends are still reached.

### Consequences

- Good, because the keeper ends a session's backends on the primary and on every standby, with no
  access to the API, and D-171's "no service account's token" stands.
- Good, because a pod that joins appears in DNS without a change by hand.
- Bad, because a new pod is seen only after DNS's cache gives it, up to 30 seconds on CoreDNS's
  default. A pod that has just joined is not ready, and `-ro` and `-r` send it no connection
  until it is, so a session's backend there is rarely missed; a client that connects to the pod's
  address directly is.
- Bad, because the name checked is the instance's, not the pod's: any pod of the instance passes
  for another. Every pod of an instance serves one certificate today (D-59), so nothing changes.
- Bad, because one more object per instance, and a `Cluster` kept from before this record, or
  made by hand, needs its Service written too.
- Neutral: a session's client still reaches an instance through the Services CloudNativePG makes;
  the headless Service is for the keeper, and the network rules let only the keeper's pods use it
  to reach 5432.

### Confirmation

- The chart's tests: each instance in `dataResources.postgres` has its `ehos-pods-<instance>`
  Service, headless, publishing pods that are not ready, kept on uninstall.
- `test/cluster/keeper_test.exs`, on CI's Cluster job: a session's connection to a standby, on an
  instance of two pods, is ended at its time with the governance plane and the operator scaled to
  nothing.

## Pros and cons of the options

### A headless Service per instance, which the chart writes

- Good, because DNS alone, a standard mechanism, gives every pod's address.
- Bad, because one more object per instance, and a delay of DNS's cache for a new pod.

### The same Service, made by CloudNativePG

- Good, because CloudNativePG keeps it with the instance.
- Bad, because it was not tried: whether CloudNativePG takes `clusterIP: None` and
  `publishNotReadyAddresses` in its template is not read, and a later version could refuse it.

### The standbys read from the primary

- Good, because no new object.
- Bad, because `client_addr` in `pg_stat_replication` needs `pg_read_all_stats`, which also shows
  the text of every backend's statement, the applications' among them.
- Bad, because a pod that is not streaming yet, or one fed by a cascade, is missed.

### `-r`, until every pod has answered

- Good, because nothing new.
- Bad, because nothing bounds how many connections reach every pod; a pod can be missed for a
  sweep or more.

### Read access to `EndpointSlice`s

- Good, because it is exact and immediate.
- Bad, because it puts a token in a pod whose role can end any connection, and changes D-171's "no
  service account's token"; a compromised keeper reads where every pod runs.

### A keeper beside PostgreSQL in each instance's pod

- Good, because it reaches its pod over the local socket.
- Bad, because CloudNativePG takes another container only through its plugin interface (CNPG-I), a
  mechanism EHOS does not use; the keeper's certificate would be in every instance's pod.

## More information

Decided under [#1600](https://github.com/EmpoweredHouse/eh-os/issues/1600), where the options were
put and the user chose.

- Kubernetes,
  [headless Services](https://kubernetes.io/docs/concepts/services-networking/service/#headless-services):
  with a selector, DNS answers an A record per ready endpoint, and per endpoint that is not ready
  with `publishNotReadyAddresses`.
- CloudNativePG 1.30,
  [Services](https://cloudnative-pg.io/docs/1.30/service_management): `-rw`, `-ro`, `-r`.

Not checked: more than one standby; a failover during a session; how long CoreDNS caches the answer
on the installations' own clusters.

Revisit if:

- CloudNativePG makes a headless Service per instance of its own;
- the instances' pods get certificates of their own, when the keeper can verify a pod's name.
