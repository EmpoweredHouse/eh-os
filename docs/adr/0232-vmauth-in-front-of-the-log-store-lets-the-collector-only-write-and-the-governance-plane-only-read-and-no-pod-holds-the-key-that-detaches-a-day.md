---
status: accepted
date: 2026-12-15
decision-makers: [Emil]
consulted: [D-94, D-104, D-115, D-225, the red team of this record]
---

# D-232 · vmauth in front of the log store lets the collector only write and the governance plane only read, and no pod holds the key that detaches a day

Amends [D-94](0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md):
its bullet "The store is reachable only from the collector and the governance plane's server", and
its consequence that accepts one credential for writing and querying while an installation has one
node.

*Amended by [D-233](0233-ehos-s-own-lines-are-kept-in-a-victorialogs-of-their-own-behind-the-same-vmauth-which-sends-each-request-to-the-store-of-its-tenant.md) (accepted, 15 December 2026):* each
route also matches the tenant, and sends the request to the store that keeps it.

## In short

The log store keeps every log line of the installation, OpenBao's audit among them. Today the
program that collects the lines and the console that reads them hold the same password. That
password can write, read, and hide a whole day of lines. So an attacker in the console can add false
lines to the store, or hide the day of a break-in. After this decision, a proxy stands in front of
the store. The collector's password can only write lines, and the console's password can only read
them. No program holds the key that hides a day. A break-in in the console then cannot write to the
store or hide a day in it.

## Context and problem statement

[D-94](0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md)
gave the store one Basic Auth credential (`-httpAuth.*`), which the collector writes with and the
governance plane reads with. It accepted that a compromised collector could read every tenant while
an installation has one node, and put vmauth in front before a second node. It did not name the
governance plane's write. Two reviews found more
([#560](https://github.com/EmpoweredHouse/eh-os/issues/560)):

- **The governance plane can write.** A compromised governance plane can add lines to any tenant,
  OpenBao's audit in tenant 2 among them.
  [D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)
  already corrected D-104 to say that OpenBao's audit cannot be relied on for this reason, and
  because writing enough pushes the oldest days out.
- **Either credential can hide whole days.** At VictoriaLogs v1.53.0, `app/vlstorage/main.go` guards
  `/internal/partition/{attach,detach,list,snapshot/*}` with `-partitionManageAuthKey`, and
  `lib/httpserver`'s `CheckAuthFlag` falls back to `-httpAuth.*` when that key is empty. The chart
  set no key, so the collector and the governance plane can detach a day's partition, which takes it
  out of every query. `/internal/force_merge`, `/internal/force_flush` and
  `/internal/log_new_streams` fall back the same way. `/delete/*` stays off without
  `-delete.enable`.

[D-225](0225-an-installation-s-evidence-leaves-the-server-over-otlp-to-a-receiver-the-company-holds-its-security-logs-and-its-audit-record-as-log-lines.md)
makes these lines evidence that leaves the server. The copy in the store is still what EHOS shows
and what an investigation reads first, and its plan
([logs and audit as evidence](../plans/logs-and-audit-as-evidence.md)) expects that no credential a
pod holds can remove a line from it.

## Decision drivers

1. **Each holder reaches only what it does.** The collector inserts; the governance plane selects.
2. **No client can hide or reorder what the store holds**: none holds a key to the partition,
   merge, flush or delete paths.
3. **An upgrade keeps the logs and needs no step from the person who runs the installation**, unless
   they named their own Secret.
4. **Pinned, community-proven parts**, configured once with the chart (D-94, driver 3).
5. **It fits a small server.**

## Considered options

1. **vmauth in front of the store**, one user for the collector that reaches only the OTLP insert
   path and one for the governance plane that reaches only the query and tail paths. The store's
   administrative paths get keys that only the store reads. The store keeps no Basic Auth of its own:
   its network rule admits only vmauth.
2. **The same, and the store keeps its own Basic Auth**, with a third credential that only vmauth
   holds and sends on every request, in the same Secret as the two others.
3. **The same as 2, with the store's credential and the key in a Secret of the chart's own**,
   generated even when the person names a Secret for the two clients.
4. **No proxy, only the keys.** The administrative paths get keys, and the one credential stays.
5. **OpenBao's audit on a path the governance plane cannot reach**, such as a second store the
   governance plane does not read, and the one credential stays for the rest.

## Decision outcome

Chosen option: **"vmauth in front of the store"**, because it is the only option that takes the
write from the governance plane and the read from the collector (driver 1) as well as the keys
(driver 2), with every credential in one Secret that a render without the cluster can be given
whole (driver 3).

- **vmauth** (VictoriaMetrics' authorizing proxy, Apache-2.0), pinned by digest per EHOS version
  (v1.158.0 when this was decided), runs as one pod beside the store with no volume and no Kubernetes
  token. Its configuration is a ConfigMap whose passwords are `%{…}` placeholders, filled from the
  Secret through the environment, so no password sits in a ConfigMap.
- **Two users, each with exact paths.** `collector` reaches `/insert/opentelemetry/v1/logs` only.
  `governance` reaches `/select/logsql/query` and `/select/logsql/tail` only, the two paths
  `Ehos.Telemetry` uses. vmauth cleans a path before it matches it whole. Every other path, and a
  request with no or a wrong credential, is refused by vmauth and never reaches the store. vmauth
  removes the client's `Authorization` header before it forwards a request.
- **The governance plane's user has room for every tail.** A live tail holds a request for up to an
  hour (D-97), and each server follows at most 200. The user may hold 200 a replica and 100 more,
  so tails never take the room a reading needs.
- **The store's administrative paths have keys.** `-partitionManageAuthKey`, `-forceMergeAuthKey`,
  `-forceFlushAuthKey`, `-logNewStreamsAuthKey`, `-deleteAuthKey` and `-pprofAuthKey` read one
  random key from a file that only the store mounts. With no `-httpAuth.*`, an empty key would open
  these paths, so the chart refuses a named Secret whose keys are not at least 16 letters and digits
  when it can read it.
- **The paths a cluster of VictoriaLogs uses between its nodes are off**
  (`-internalinsert.disable`, `-internalselect.disable`). They write and read every tenant, and a
  single node has no use for them.
- **The store has no Basic Auth.** Its network rule admits vmauth alone, on its port. vmauth's
  network rule admits the collector and the governance plane's server on its proxy port, and its
  health port is not opened to any pod.
- **The Secret** the chart generates, or the one named in `telemetry.store.existingSecret`, holds
  `collector-password`, `governance-password` and `admin-key`, letters and digits only. The chart
  generates each key it does not find, keeps the ones it finds, and drops the old `password`, so an
  upgrade replaces every credential the two clients held. A named Secret that lacks a key fails the
  install or upgrade with a message that names the key, when Helm can read it; a render without the
  cluster cannot, and the pods then wait for the key.
- **Traffic stays plain HTTP inside the installation**, as before
  ([#562](https://github.com/EmpoweredHouse/eh-os/issues/562)).

### Consequences

- Good, because a compromised governance plane can no longer write to the store, so it cannot add
  lines to OpenBao's audit or to any application's logs through the store's credential.
- Good, because a compromised collector can no longer read the store. It still reads the current
  logs of the pods on its node from their files.
- Good, because no client can detach a partition, merge, flush or delete, and the store no longer
  takes its password as a fallback for those paths.
- Good, because the collector's configuration is still written once with the chart, and vmauth's
  too.
- Bad, because the oldest days can still be pushed out without any credential of the store. The
  store drops its oldest days when the node's disk passes its limit, and anything that writes to that
  disk counts: an application that logs a lot, a database volume, or a workload a compromised
  governance plane deploys (D-115). So D-104's trace stays as D-115 corrected it. Mitigation: step
  1.2 of the plan gives EHOS's own lines a store and a volume of their own, and D-225 sends evidence
  off the server.
- Bad, because a compromised collector can still write any line to either tenant, attributed as it
  likes, and dated on any day the store still keeps: `-maxBackfillAge` is unset, since a collector
  that reads its files again after an outage sends old lines. Mitigation: the collector runs
  read-only, non-root, with no capability, and opens only OTLP to the environments.
- Bad, because a compromised governance plane still writes its own lines, which the collector
  collects into EHOS's tenant as any pod's. They carry its pod's name, never OpenBao's.
- Bad, because the store now trusts its network rule for insert and select, with no password behind
  it. A process on the node, and a person whose role lets them port-forward to the store's pod,
  reach those paths. Mitigation: root on the node reads every Secret, an installation administrator
  already holds every credential, and the administrative paths keep their key. Option 2 would close
  it at the cost of a third credential whose Basic Auth form a named Secret would carry too.
- Bad, because vmauth holds both passwords and is the one pod the store answers on insert and
  select: a compromised vmauth writes and reads every tenant, as the one credential did. It still
  holds no key to the administrative paths.
- Bad, because vmauth is one more pod that every read and write passes through. When it is down,
  the collector retries and then drops, as when the store is down (FM-10), and the console reports
  the store unavailable. It holds about 30 MiB of memory.
- Bad, because a person who named their own Secret must add three keys before they upgrade. The
  chart refuses the upgrade until they do when it can read the Secret, and the chart's README says
  how.
- Bad, because during the upgrade a collector or a server still on the old version reaches neither
  the store nor the proxy, until its pod is replaced. The collector keeps its place in the files and
  sends again once replaced; lines past its retries are dropped, as in an outage of the store.
- Bad, because a backup through the store's snapshots, when one is decided, needs the partition
  key, which also detaches a day: whoever holds it for the backup holds that too. That backup needs
  a decision of its own.
- Neutral: a changed password reaches vmauth and the collector only when their pods restart, and
  the store reads a changed key within seconds.

### Confirmation

- The chart's tests (`deploy/charts/ehos/tests/telemetry_test.yaml`): vmauth's users, their exact
  paths and the governance plane's room, the removed `Authorization` header, the keys and the
  disabled paths on the store's flags, no `-httpAuth` on the store, the network rules (the store
  admits only vmauth; vmauth admits only the collector and the governance plane's server), the
  Secret's keys kept on upgrade and the old password replaced, and the refusal of a named Secret
  without its keys or with an empty one.
- Cluster tests:
  - `test/cluster/telemetry_test.exs`: through vmauth, the governance plane's credential is refused
    on the insert paths, `/internal/partition/detach`, `/internal/force_merge` and a path that climbs
    out of `/select`, and answered on a query. The collector's credential is refused on the query,
    the tail and `/internal/partition/detach`, and answered on an insert. A request without a
    credential, or with a wrong one, is refused. Reached directly, the store refuses
    `/internal/partition/list`, `/internal/force_merge` and `/internal/force_flush` without its key,
    and answers the list with it, which shows the key is set. A pod with the collector's labels does
    not reach the store itself.
  - `test/cluster/governance_egress_test.exs`: the governance plane reaches vmauth's proxy port, and
    neither the store nor vmauth's health port.
- The existing cluster tests of reading and following logs pass through vmauth.

## Pros and cons of the options

### vmauth, the store with no Basic Auth

- Good, because every credential a client holds reaches only what that client does.
- Good, because the Secret holds only random strings, so a named Secret is easy to write.
- Bad, because the store's insert and select rely on its network rule.

### vmauth, the store keeps its own Basic Auth

- Good, because a client that passes the network rule still needs a password.
- Bad, because vmauth sends the store's credential as a header it cannot compute from a password:
  the Secret would carry the password and its Basic Auth form, and keep the two in step.
- Bad, because the clients that could pass the network rule already hold more than that password.

### vmauth, the store's credential in a Secret of the chart's own

- Good, because the store keeps its Basic Auth, and a named Secret needs two keys, not three.
- Bad, because a render without the cluster, the reason a Secret is named, would make that Secret
  again on every render: a new store password and key each time, a restart of vmauth to read it,
  and an object that never matches what the tool rendered.

### Only the keys

- Good, because it adds no pod.
- Bad, because the governance plane can still write OpenBao's audit, and the collector can still
  read every tenant.

### OpenBao's audit apart, one credential

- Good, because the audit alone becomes unreachable to the governance plane.
- Bad, because every application's lines and EHOS's own stay writable by the governance plane and
  readable by the collector, and the partition paths need keys anyway.
- Bad, because step 1.2 of the plan already moves EHOS's own lines to a store of their own; this
  option would leave that store as open as this one.

## More information

Decided under [#560](https://github.com/EmpoweredHouse/eh-os/issues/560), step 1.1 of the plan
[logs and audit as evidence](../plans/logs-and-audit-as-evidence.md). The verification of the
partition paths at VictoriaLogs v1.53.0 is the 13 December 2026 comment there. vmauth's behaviour
was read in `app/vmauth/main.go`, `auth_config.go` and `target_url.go` at v1.158.0: a client's
headers forwarded unless a `headers` entry replaces them, `%{ENV}` placeholders, anchored and
cleaned `src_paths`, `-httpInternalListenAddr`, and a limit of concurrent requests per user. Both
were tried in containers on 15 December 2026, outside the cluster. The red team's report is a
comment on [#560](https://github.com/EmpoweredHouse/eh-os/issues/560).

Revisit if VictoriaLogs gains per-path or per-tenant credentials of its own, which would make the
proxy unnecessary, when a backup of the store is decided, or when TLS inside the installation is
decided, since vmauth is where it would end.
