---
status: proposed
date: 2026-12-13
decision-makers: [Emil Wojtaszek]
consulted: []
---

# D-225 · An installation's evidence leaves the server over OTLP to a receiver the company holds: its security logs, and its audit record as log lines

## Context and problem statement

After an incident or a break-in, the company that owns an installation must explain what happened:
who did what, from which address, and when. An operator of critical infrastructure must do so under
NIS2 and the national law that carries it, and wants the evidence kept apart from the installation
from its first day. [REQ-07](../REQUIREMENTS.md#req-07) names NIS2 among the obligations EHOS helps
a company meet.

Today the evidence is on the server's disk alone, and part of it is not kept at all. A red/blue team
review on 13 December 2026 found, and the milestone
[Logs and audit as evidence](https://github.com/EmpoweredHouse/eh-os/milestone/36) tracks:

- The audit record ([D-39](0039-audit-record-of-platform-decisions.md)) is a table in the governance
  database, with no copy anywhere else (#249, #2448). Its owner can rewrite it and nothing shows it
  ([G-21](../ADR.md#g-21), #569).
- The logs ([D-93](0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md),
  [D-94](0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md))
  stay 7 days in VictoriaLogs on the same disk, and one workload can push EHOS's own lines and
  OpenBao's audit out of it after 2 days (#2443).
- The ingress controller's requests, the API server's actions and the server's own logs are not
  collected (#2313, #561).

D-93 treats logs as telemetry: losing them is accepted, losing business work is not. That holds for
an application's logs. It does not hold for the records an investigation needs, which this record
calls evidence.

## Decision drivers

1. The evidence is kept where the people who administer the installation cannot change or delete
   it: a person with root on the server or cluster-admin is the actor an investigation must assume.
2. It works from the first installation of a company that asks for it, with what EHOS has now.
3. It works on every server EHOS installs on, with or without a cloud account.
4. The company chooses where its evidence lives and for how long, since the law that binds it is its
   own.
5. A lost or a changed audit row can be found, if not prevented.
6. A later, stronger design stays open.

## Considered options

1. **OTLP to a receiver the company holds.** The collector sends the evidence over OTLP to the
   endpoint the chart names (`telemetry.destination`, today's mechanism). The audit record goes the
   same way, as a log line EHOS writes after each row commits. The company's receiver keeps it.
2. **An object store with a retention lock.** The collector writes the security logs, and EHOS
   writes the audit rows through an outbox, to a bucket under a retention lock (GCS Bucket Lock, S3
   Object Lock in compliance mode, an OCI retention rule), through the S3 API, with a credential
   that may only create objects.
3. **A cloud provider's log service.** A log bucket with locked retention in Cloud Logging, or its
   counterpart on another cloud, written by a relay with the provider's identity.

## Decision outcome

Chosen option: **"OTLP to a receiver the company holds"**, because it uses what the collector and
the chart already do, so a company can have its evidence off the server with its first installation,
on any server, in the tool it chooses. What it leaves to the receiver is written down as the
receiver's duty, and the object store stays open as a later step (#2448, #2449).

### What counts as evidence

- The audit record ([D-39](0039-audit-record-of-platform-decisions.md)).
- OpenBao's audit.
- The API server's audit log (#561).
- The ingress controller's access log: the request, the client's address, the time (#2313).
- The server's journal for sshd, sudo and k3s (#2313).
- EHOS's own logs, the platform tenant of D-94.

An application's logs are not evidence. They stay telemetry under D-93: 7 days in the store, and to
the destination only when the chart sends them there.

### How the evidence leaves the server

- **One receiver for evidence.** The chart names an OTLP/HTTP endpoint for evidence. The collector
  sends every line above to it, as well as to the store on the server. An application's logs go
  there only if the installation administrator says so.
- **The audit record as log lines.** After a row of `audit_events` commits, the server that wrote it
  writes the row as one JSON line marked as audit. The line holds every column of the row.
- **A chain per writer.** Each server instance numbers the audit lines it writes from 1, and each
  line carries the hash of the line before it and the instance's identity. A missing or a changed
  line at the receiver shows as a gap or a broken hash in one instance's chain.
- **Lines that survive an outage.** The collector keeps what it has not sent in a bounded queue on
  the node's disk, retries with no time limit, and counts what it drops (#450). A drop is visible to
  a person, not silent.
- **What a workload cannot evict.** EHOS's own logs and OpenBao's audit get a volume of their own in
  the store, so a flood from an application cannot push them out before they are sent (#2443).

### What the receiver must do

EHOS cannot check the receiver. The installation guide states what the company must give it, as a
condition of calling the copy evidence:

- The receiver is administered by people other than the installation administrators.
- Its retention is set by the company, as the law that binds the company requires, and no
  installation administrator can shorten it.
- The credential the chart holds may only write. It cannot read, delete or change retention.
- EHOS sets no retention for the receiver and checks none. The store on the server keeps its own
  7 days.

### Consequences

- Good, because a company gets its evidence off the server with configuration, not new code: the
  collector already speaks OTLP and the chart already names a destination.
- Good, because it works for a server with no cloud: the receiver is any address the server reaches.
- Good, because the company keeps its evidence in the tool its security team reads (a SIEM, Loki,
  Elastic, a cloud's log service), not in a format of EHOS's own.
- Good, because a gap or a change in the copy of the audit record shows in a writer's chain.
- Bad, because EHOS guarantees nothing about the receiver. A receiver an installation administrator
  can empty makes the copy worthless. Mitigation: the guide states the receiver's duties, and the
  console says when no receiver for evidence is set.
- Bad, because the audit line is written after the commit, outside the transaction. A row is lost
  from the copy when the server stops between the commit and the line, and a row deleted from the
  database before its line leaves is not in the copy at all. Mitigation: the chain shows the first
  case as a missing line only when the line was numbered; the window is seconds. The outbox of #2448
  closes both and stays open as the next step.
- Bad, because the credential is a static header in a Secret in `ehos-system`, which cluster-admin
  can read. With a write-only credential, that lets them add lines, not remove them. Short-lived
  identities need a relay the company runs (#2444).
- Bad, because the chain proves the copy is whole and unchanged, not that the database is. A row
  the database's owner rewrites after its line left shows only when someone compares the database
  with the copy. [G-21](../ADR.md#g-21) is closed only for rows already sent.
- Bad, because the server's journal needs the `journald` receiver, which runs `journalctl`. The
  collector's contrib image does not ship it (to verify in #2313); the collector may need an image of
  its own or a second agent.
- Neutral: the store on the server stays as D-94 built it, for reading logs through EHOS.

### Confirmation

- A chart test: with a receiver for evidence set, the collector's configuration sends the platform
  tenant, the audit lines and the security sources to it, and an application's logs only when the
  chart says so.
- A test of `Ehos.Audit`: a committed row writes one audit line with the next number and the hash
  of the line before; a rolled-back row writes none.
- The closing test of the milestone (#2450): the address of a request, the person behind a
  `kubectl` action and the gap left by a lost audit line are all found in the copy at the receiver.

## Pros and cons of the options

### OTLP to a receiver the company holds

- Good, because it needs no new store, client or credential type in EHOS.
- Good, because the company's own tools read the copy.
- Bad, because immutability and retention are the receiver's, so EHOS states them as duties instead
  of enforcing them.
- Bad, because the audit record travels as log lines, outside its transaction.

### An object store with a retention lock

- Good, because the lock is the provider's and no one, the bucket's own administrators included,
  deletes an object before its retention ends.
- Good, because the S3 API reaches AWS, Google Cloud Storage, Oracle, OVH and MinIO with one client.
- Bad, because the audit record needs an outbox and a process that exports it (#2448), and reading
  the copy needs tools EHOS does not have.
- Bad, because each provider sets its lock differently, so the guide needs a section for each.
- Bad, because it is weeks of work before a company has any copy.

### A cloud provider's log service

- Good, because the provider gives retention locks, search and alerts.
- Bad, because it needs an integration for each provider and does nothing for a server with no
  cloud account.

## More information

Decided under #2447, in the milestone
[Logs and audit as evidence](https://github.com/EmpoweredHouse/eh-os/milestone/36).

Amends [D-93](0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md):
the records listed above are evidence, not telemetry, and their loss is not accepted. Amends
[D-39](0039-audit-record-of-platform-decisions.md): the audit record has a copy off the server, as
log lines. Narrows [G-21](../ADR.md#g-21) to rows changed before their line left, and to the
database itself.

Revisit when:

- a company asks for proof that the copy is complete, not that a gap shows;
- an audit line is lost while the server stops between commit and line;
- a receiver's duties prove too hard for a company to meet;
- then the object store of option 2, with the outbox of #2448 and the seals of #2449, replaces the
  audit lines.
