---
status: accepted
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
  database, with no copy anywhere else
  ([#249](https://github.com/EmpoweredHouse/eh-os/issues/249),
  [#2448](https://github.com/EmpoweredHouse/eh-os/issues/2448)). Its owner can rewrite it and
  nothing shows it ([G-21](../ADR.md#g-21),
  [#569](https://github.com/EmpoweredHouse/eh-os/issues/569)).
- The logs ([D-93](0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md),
  [D-94](0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md))
  stay 7 days in VictoriaLogs on the same disk, and one workload can push EHOS's own lines and
  OpenBao's audit out of it after 2 days
  ([#2443](https://github.com/EmpoweredHouse/eh-os/issues/2443)). Lines in flight are lost when the
  collector restarts ([#450](https://github.com/EmpoweredHouse/eh-os/issues/450)).
- The ingress controller's requests, the API server's actions and the server's own logs are not
  collected ([#2313](https://github.com/EmpoweredHouse/eh-os/issues/2313),
  [#561](https://github.com/EmpoweredHouse/eh-os/issues/561)).

D-93 treats logs as telemetry: losing them is accepted, losing business work is not. That holds for
an application's logs. It does not hold for the records an investigation needs, which this record
calls evidence.

## Decision drivers

1. The evidence is kept where the people who administer the installation cannot change or delete
   it: a person with root on the server or cluster-admin is the actor an investigation must assume.
2. A company has its evidence off the server soon, with as little new machinery as possible.
3. It works on every server EHOS installs on, with or without a cloud account.
4. The company chooses where its evidence lives and for how long, since the law that binds it is its
   own.
5. A lost or a changed audit line can be found, if not prevented.
6. A later, stronger design stays open.

## Considered options

1. **OTLP to a receiver the company holds.** The collector sends the evidence over OTLP to an
   endpoint the chart names for evidence. The audit record goes the same way, as a log line EHOS
   writes after each row commits. The company's receiver keeps it.
2. **An object store with a retention lock.** The collector writes the security logs, and EHOS
   writes the audit rows through an outbox, to a bucket under a retention lock (GCS Bucket Lock, S3
   Object Lock in compliance mode, an OCI retention rule), through the S3 API, with a credential
   that may only create objects.
3. **A cloud provider's log service.** A log bucket with locked retention in Cloud Logging, or its
   counterpart on another cloud, written by a relay with the provider's identity.

## Decision outcome

Chosen option: **"OTLP to a receiver the company holds"**, because it reuses the collector's OTLP
export, which already runs, and needs no new store, client or credential type in EHOS. A company
reads the copy in the tool its security team already uses, on any server. What the receiver must do
is written down as its duty, and the object store stays open as a later step
([#2448](https://github.com/EmpoweredHouse/eh-os/issues/2448),
[#2449](https://github.com/EmpoweredHouse/eh-os/issues/2449)).

### What counts as evidence

- The audit record ([D-39](0039-audit-record-of-platform-decisions.md)).
- OpenBao's audit.
- The API server's audit log.
- The ingress controller's access log: the request, the client's address, the time.
- The server's journal for sshd, sudo and k3s.
- EHOS's own logs, the platform tenant of D-94.

An application's logs and the workloads' traces are not evidence. They stay telemetry under D-93.

### Where the evidence goes

- **A receiver of its own.** The chart takes a second endpoint, for evidence, apart from
  `telemetry.destination`. The collector sends every line above there, and to the store on the
  server. `telemetry.destination` keeps its meaning: when it is set, every log line goes there, the
  audit lines among them, and the traces. A receiver for evidence does not depend on it.
- **Outside the cluster, over https.** The chart refuses an endpoint for evidence in the cluster or
  over plain http, since cluster-admin administers anything in the cluster.
- **What a workload cannot evict.** EHOS's own logs and OpenBao's audit get a volume of their own in
  the store, so a flood from an application cannot push them out
  ([#2443](https://github.com/EmpoweredHouse/eh-os/issues/2443)).
- **What leaves is redacted first.** The collector drops the path tokens and the query string of an
  access line, and the arguments of a sudo command, before a line leaves.

### How the audit record travels

- **One line per row.** After a row of `audit_events` commits, the server that wrote it writes one
  line for the row, through a log handler of its own. The handler has no level filter, so a busy
  server does not silently lose an audit line to the logger's own overload protection.
- **A decision never waits for its line.** One process per server instance numbers the lines and
  chains them, outside the transaction. Lines are dropped only when its queue is full, and it counts
  each drop and says so in its next line.
- **The row travels as one opaque value.** The line carries the row's canonical JSON as one string,
  and its hash is over that string. The collector passes it unchanged: it does not parse, flatten or
  redact it, so the receiver can check the hash.
- **A chain per writer.** Each line holds its number, the hash of the line before it, and the
  identity of the pod that wrote it. The collector sets that identity from the file the line came
  from, never from what the line says.
- **A heartbeat.** Each instance writes a line with the head of its chain every minute, also when no
  row commits. A receiver that hears nothing from a live instance can alert. A chain that starts
  again, after a restart, says so in its first line, with its start time.
- **Only EHOS can write an audit line.** The receiver trusts a line as audit only when the collector
  attributes it to the governance plane's pods in EHOS's namespace. The collector drops the audit
  mark from a line of any other source.

### What the receiver must do

EHOS cannot check the receiver. The installation guide states what the company must give it, as a
condition of calling the copy evidence:

- The receiver is administered by people other than the installation administrators.
- Its retention is set by the company, as the law that binds the company requires, and no
  installation administrator can shorten it.
- The credential the chart holds may only write. It cannot read, delete or change retention.
- The receiver alerts when an instance's heartbeat stops.
- Its administrators can read personal data and the names of secrets. The company decides who they
  are.

EHOS sets no retention for the receiver and checks none. The store on the server keeps its 7 days.

### Consequences

- Good, because a company gets its evidence off the server through the collector's export, which
  already runs, and reads it in its own tool: a SIEM, Loki, Elastic, a cloud's log service.
- Good, because it works for a server with no cloud: the receiver is any https address the server
  reaches.
- Good, because a gap, a change or a stop in the copy of the audit record shows at the receiver: a
  missing number, a broken hash, or a silent heartbeat.
- Bad, because it is new work, not configuration: the audit lines and their process in `Ehos.Audit`,
  a second endpoint in the chart, the redaction, a disk-backed queue in the collector
  ([#450](https://github.com/EmpoweredHouse/eh-os/issues/450)), a volume of its own in the store
  ([#2443](https://github.com/EmpoweredHouse/eh-os/issues/2443)), and the sources not collected yet
  ([#2313](https://github.com/EmpoweredHouse/eh-os/issues/2313),
  [#561](https://github.com/EmpoweredHouse/eh-os/issues/561)). Mitigation: each part ships alone,
  and the first one gives a copy. Option 2 needs all of this as well, except the redaction for the
  audit line, and its own store and outbox on top.
- Bad, because EHOS guarantees nothing about the receiver. A receiver an installation administrator
  can empty makes the copy worthless. Mitigation: the guide states the receiver's duties, and the
  console says when no receiver for evidence is set.
- Bad, because the chain covers only lines that reached the receiver. A row whose server stops
  between the commit and the line has no line, and the chain cannot show it. A row the database's
  owner deletes or rewrites after its line left shows only when someone compares the database with
  the copy. Lines still queued when a server stops, after its last heartbeat, are lost unseen, and
  a new chain cannot tell a restart from a cut tail. Mitigation: `ehosctl` gives the rows with their
  hashes, for the comparison with the database. The outbox
  of [#2448](https://github.com/EmpoweredHouse/eh-os/issues/2448) closes the first case.
- Bad, because the hash is not keyed. A person with root on a node can stop the collector, change
  the lines not yet sent, on the node's disk, and compute the chain again. The copy then holds what
  left before the compromise, and a silent heartbeat afterwards. Mitigation: the heartbeat alert.
  The signed seals of [#2449](https://github.com/EmpoweredHouse/eh-os/issues/2449) close it.
- Bad, because the credential is a static header in a Secret in `ehos-system`, which cluster-admin
  can read. With it, they cannot delete, but they can send audit lines and whole chains, under any
  identity, straight to the receiver, which has no list of the real instances. Cluster-admin can
  also change the endpoint or stop the collector. Mitigation: the receiver's alert on a silent
  heartbeat; a relay the company runs with a short-lived identity
  ([#2444](https://github.com/EmpoweredHouse/eh-os/issues/2444)).
- Bad, because the governance plane decides which audit lines exist. A compromised governance plane
  stops writing them, or writes rows it chose
  ([#571](https://github.com/EmpoweredHouse/eh-os/issues/571)). Mitigation: a stopped writer shows
  as a silent heartbeat.
- Bad, because personal data leaves the installation for a receiver EHOS cannot erase from: every
  column of each audit row, and EHOS's own logs. A person named in a row already cannot be erased
  from the audit record ([#570](https://github.com/EmpoweredHouse/eh-os/issues/570)); the copy makes
  that last for the receiver's retention. Mitigation: the company decides the retention and who
  administers the receiver.
- Bad, because a line the bounded queue drops is lost. A loss is counted and shown, not prevented.
- Bad, because the server's journal needs the `journald` receiver, which runs `journalctl`. The
  collector's contrib image does not ship it, to verify under
  [#2313](https://github.com/EmpoweredHouse/eh-os/issues/2313); the collector may need an image of
  its own or a second agent.
- Neutral: the store on the server stays as D-94 built it, for reading logs through EHOS.

### Confirmation

- [P-1](../TESTING.md#a1-the-nine-properties), the audit record (`test/ehos/audit_test.exs`), gains: a committed row writes
  one audit line with the next number and the hash of the line before; a rolled-back row writes
  none; a decision does not wait when the line's queue is full.
- [FM-10](../TESTING.md#outages), the collector unavailable, gains: evidence the collector could not send is
  counted, and the count reaches the receiver once it can.
- A chart test: with a receiver for evidence set, the collector sends the platform tenant, the audit
  lines and the security sources there, and neither an application's logs nor traces; the
  destination still gets every line; an audit line
  reaches the exporter unchanged; the chart refuses an endpoint for evidence in the cluster or over
  http.
- The closing test of the milestone
  ([#2450](https://github.com/EmpoweredHouse/eh-os/issues/2450)) checks the chain at the receiver,
  not in EHOS. It finds the address of a request, the person behind a `kubectl` action, a missing
  audit line and a stopped heartbeat.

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
- Bad, because the audit record needs an outbox and a process that exports it, and reading the copy
  needs tools EHOS does not have.
- Bad, because each provider sets its lock differently, so the guide needs a section for each.
- Bad, because it needs everything option 1 needs to collect the security sources, and a store and
  an outbox on top, before a company has any copy.

### A cloud provider's log service

- Good, because the provider gives retention locks, search and alerts.
- Bad, because it needs an integration for each provider and does nothing for a server with no
  cloud account.

## More information

Decided under [#2447](https://github.com/EmpoweredHouse/eh-os/issues/2447), in the milestone
[Logs and audit as evidence](https://github.com/EmpoweredHouse/eh-os/milestone/36).

Amends [D-93](0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md):
the records listed above are evidence, not telemetry, and their loss is counted and shown. Amends
[D-39](0039-audit-record-of-platform-decisions.md): the audit record has a copy off the server, as
log lines. Narrows [G-21](../ADR.md#g-21): a change to a line already received shows, a change to
the database or to a line not yet sent does not.

Revisit when:

- a company asks for proof that the copy is complete, not that a gap shows;
- an audit line is lost while the server stops between commit and line;
- a receiver's duties prove too hard for a company to meet;
- then the object store of option 2, with the outbox of
  [#2448](https://github.com/EmpoweredHouse/eh-os/issues/2448) and the seals of
  [#2449](https://github.com/EmpoweredHouse/eh-os/issues/2449), replaces the audit lines.
