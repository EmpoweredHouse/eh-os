---
status: superseded by D-240
date: 2026-09-30
decision-makers: [Emil]
consulted: [Postgrex 0.22.4, D-59]
---

# D-61 · Workloads connect to their database without channel binding, since Postgrex does not offer it, and the risk D-59 meant to close is accepted until it does

Superseded by [D-240](0240-ehos-and-its-applications-require-channel-binding-on-a-database-login-and-a-database-outside-the-installation-can-lower-it.md): Postgrex 0.23.1 offers channel binding, and EHOS will require it (accepted, 16 December 2026, not built yet).

Amends [D-59](0059-cert-manager-issues-and-trust-manager-copies-the-data-ca.md), which is
accepted: its bullet "a workload connects with `channel_binding=require`" does not hold. D-59
keeps its text; a note on it points here.

## Context and problem statement

D-59 has cert-manager keep the data resources' CA in its own namespace, and names what its key
still allows: whoever holds it, and sits on the network path between a workload and its database,
can present a certificate for the database's name, which the workload's `verify-full` accepts.
D-59 closed that by channel binding: with `channel_binding=require`, the client binds its
SCRAM-SHA-256 login to the TLS connection it made (SCRAM-SHA-256-PLUS), so an impostor cannot
relay the login to the real server.

EHOS's workloads are Phoenix applications, which reach PostgreSQL through Postgrex. Postgrex
0.22.4, its latest release on 30 September 2026, speaks SCRAM-SHA-256 only, without the `-PLUS`
variant, and offers no channel binding option. The bullet cannot be met.

## Decision drivers

1. What is written is what holds: a mitigation that cannot be configured is not one.
2. Applications stay on the stack EHOS builds them with, Phoenix and Postgrex.
3. Step 5b is not held up by work in another project.

## Considered options

1. **Accept the risk until Postgrex offers channel binding**, keeping passwords over TLS with
   `verify-full`.
2. **Client certificates instead of passwords** for applications' roles, which an impostor cannot
   relay.
3. **Add SCRAM-SHA-256-PLUS to Postgrex first**, and wait for its release.

## Decision outcome

Chosen option: **"Accept the risk until Postgrex offers channel binding"**, chosen by the user on
30 September 2026, because the attack needs both the data CA's key, which only cert-manager and
trust-manager can read and an admission policy keeps to `ehos-data`'s certificates, and a position
on the cluster's network between a workload and its database.

- A workload connects over TLS with `verify-full` against the data CA, with its role's password,
  and without channel binding.
- When Postgrex offers channel binding, workloads require it, and this record is superseded.

### Consequences

- Good, because nothing changes in how applications are built or connect.
- Bad, because a holder of the data CA's key on the network path can relay a workload's login and
  read and write its schema, for as long as it holds the path. Mitigation: the key's readers are
  two controllers of the cert-manager project; the `ClusterIssuer` issues only in `ehos-data`
  (D-59's policy); the network rules confine who reaches an instance (D-54, step 5b's egress).
- Neutral: client certificates remain the way to close it without Postgrex, at the cost of issuing
  and delivering a certificate per role.

### Confirmation

- D-59's cluster tests keep proving that the data CA issues only in `ehos-data`.
- Postgrex's changelog is checked when it is upgraded; the first release with channel binding
  reopens this record.

## Pros and cons of the options

### Accept the risk until Postgrex offers channel binding

- Good, because it costs nothing now.
- Bad, because the relay stays possible for a holder of the key on the path.

### Client certificates instead of passwords

- Good, because an impostor cannot complete a login it does not hold the key for.
- Bad, because each role needs a certificate from CloudNativePG's client CA, in `ehos-data`, which
  must reach the environment's namespace without the operator reading it: another copy, and a
  rebuild of step 5b.

### Add SCRAM-SHA-256-PLUS to Postgrex first

- Good, because it closes the risk for every Elixir application, EHOS's included.
- Bad, because it depends on another project's review and release, and holds step 5b up.

## More information

- Postgrex 0.22.4: `Postgrex.SCRAM` sends `n,,` as its GS2 header, so no channel binding.
- Revisit when Postgrex releases SCRAM-SHA-256-PLUS, or when applications on another client join.
