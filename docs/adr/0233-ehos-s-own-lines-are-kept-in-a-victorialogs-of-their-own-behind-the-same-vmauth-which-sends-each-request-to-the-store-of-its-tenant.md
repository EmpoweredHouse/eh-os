---
status: accepted
date: 2026-12-15
decision-makers: [Emil]
consulted: [D-94, D-115, D-225, D-232, the red team of this record]
---

# D-233 · EHOS's own lines are kept in a VictoriaLogs of their own, behind the same vmauth, which sends each request to the store of its tenant

Amends [D-94](0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md):
its single store, which kept both tenants, and its limit, a share of the node's disk. Amends
[D-232](0232-vmauth-in-front-of-the-log-store-lets-the-collector-only-write-and-the-governance-plane-only-read-and-no-pod-holds-the-key-that-detaches-a-day.md):
its routes, which now choose a store by the tenant.

## In short

The log store keeps the lines of every application and EHOS's own lines, OpenBao's audit among
them. When the store grows past its limit, it drops its oldest days, for all lines together. So an
attacker who breaks in can wait two days, make one application write a lot, and the lines of the
break-in are gone. After this decision, EHOS's own lines go to a second store, with a volume and a
limit of its own. The proxy in front of the stores sends each line to the store of its tenant. The
console also stops writing a line for each ordinary request. The applications then cannot push
EHOS's lines out, and strangers cannot with ordinary requests.

## Context and problem statement

[D-94](0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md)
keeps the applications' lines (tenant `1`) and EHOS's own (tenant `2`, OpenBao's audit among them)
in one VictoriaLogs, on one volume. VictoriaLogs bounds its size by dropping whole days, the oldest
first, for every tenant at once, and always keeps the last two
([#2443](https://github.com/EmpoweredHouse/eh-os/issues/2443)). One workload that writes enough for
two days therefore removes every older line of EHOS's, the lines of a break-in among them.
[D-225](0225-an-installation-s-evidence-leaves-the-server-over-otlp-to-a-receiver-the-company-holds-its-security-logs-and-its-audit-record-as-log-lines.md)
decided that EHOS's own logs and OpenBao's audit get "a volume of their own in the store, so a
flood from an application cannot push them out", and left the shape to its plan's step 1.2.

D-94 describes the limit as the filesystem holding the data passing
`-retention.maxDiskUsagePercent`. The code says otherwise. At VictoriaLogs v1.53.0,
`lib/logstorage/storage.go`'s `watchMaxDiskSpaceUsage` adds up the size of the store's own
partitions, newest first, and drops the older days once that sum passes the percentage of the
filesystem's total size. `-retention.maxDiskSpaceUsageBytes` does the same against a number of
bytes; the two flags exclude each other. Neither looks at what else the filesystem holds. A store
turns read-only once the free space of its filesystem falls under `-storage.minFreeDiskSpaceBytes`
(10 MB unless set), whatever filled it.

On k3s a local-path volume is a directory on the node's disk, with no size enforced (D-94). A
second volume there is no wall: it only gives a second store a directory of its own. What protects
EHOS's lines is a store whose days are dropped by its own size alone, and which only EHOS's own
lines reach.

Tenant `2` holds everything EHOS's namespace writes. The console logs each request at `:info`
(`Plug.Telemetry` in `EhosWeb.Endpoint`), signed in or not. So a stranger who sends requests also
decides how much EHOS writes to tenant `2`, a few hundred a second for two days being enough to
pass a limit of a few gigabytes.

[D-232](0232-vmauth-in-front-of-the-log-store-lets-the-collector-only-write-and-the-governance-plane-only-read-and-no-pod-holds-the-key-that-detaches-a-day.md)
put vmauth in front of the store, with a user for the collector that may only insert and one for
the governance plane that may only select. A second store needs the same protections.

## Decision drivers

1. **No line whose amount an application or a stranger decides can push one of EHOS's out.**
2. **The protections of D-232 hold for both stores**: insert only for the collector, select only
   for the governance plane, no client holds a key to the administrative paths, and only vmauth
   reaches a store.
3. **An upgrade needs no step beyond passing the chart's values**, which every upgrade since D-232
   needs, including for a person who named their own Secret.
4. **Few new parts and no new credential**, on a small server (D-94, D-232).

## Considered options

1. **A second VictoriaLogs for tenant `2`, behind the same vmauth, which chooses the store by the
   request's tenant and sets the tenant it forwards.** Each store bounds its own data in bytes.
2. **The same second store, chosen by a path of its own in vmauth**, such as
   `/platform/insert/…`, which the collector's exporter and the governance plane name.
3. **The same second store, behind a vmauth of its own**, with credentials of its own.
4. **The same second store, on a volume whose size is enforced**: a storage class with quotas, a
   fixed-size image mounted as a loop device, or an `emptyDir` with a `sizeLimit`.
5. **One store, and a limit on how much each workload writes**, in the collector (step 1.4 of the
   plan).

## Decision outcome

Chosen option: **"A second VictoriaLogs for tenant `2`, behind the same vmauth"**, because it is the
only option that keeps every application line from pushing out an EHOS line (driver 1) with the
two credentials D-232 already made (drivers 2 to 4). The collector and the governance plane's reads
change nothing: they send the tenant they send today, and vmauth sends it to its store.

- **The platform store** is a second VictoriaLogs, the same image as the first, in a Deployment,
  Service and volume of its own (`telemetry-platform-store`), kept on uninstall as the first is. It
  holds tenant `2` only: EHOS's namespace, OpenBao's audit among it.
- **Each store bounds its own data in bytes**, with `-retention.maxDiskSpaceUsageBytes`:
  `telemetry.store.maxSize` (8Gi, of a 10Gi volume) for the applications' store, and
  `telemetry.store.platform.maxSize` (4Gi, of a 5Gi volume) for EHOS's own. A share of the
  filesystem, which the first store had, would let either grow to most of the node's disk on k3s.
  The limit is apart from the volume's size, so it can be raised where the disk has room and the
  storage class cannot grow a volume. The chart refuses `telemetry.store.maxDiskUsagePercent`, and
  says what replaced it. Each store keeps its own retention, 7 days unless set.
- **vmauth chooses the store by the tenant.** Each user has one route per tenant: a request whose
  `AccountID` header is `2` goes to the platform store, one whose `AccountID` is `1` to the
  applications' store. Each route sets `AccountID` and `ProjectID: 0` on what it forwards, so a
  store sees one tenant whatever the client sent. A request with another tenant, or none, matches no
  route, and vmauth refuses it. vmauth matches a header's name in any case and its value whole, and
  a request with two `AccountID` headers takes the first route either matches: the platform store,
  with tenant `2` set.
- **The same protections as the first store.** The platform store has the same keys on its
  administrative paths, read from the same `admin-key`, the same disabled cluster paths, no Basic
  Auth, a network rule that admits vmauth alone on its port and lets it reach nothing, no Kubernetes
  token, and the platform's priority class. vmauth's network rule may reach both stores.
- **No new credential.** The Secret keeps its three keys. A person who named their own Secret
  changes nothing.
- **The console writes no line at `:info` for a request or a socket's connection.**
  `Plug.Telemetry` and the LiveView socket's two transports log at `:debug`. What EHOS logs itself
  about a request, a refusal or a failure, is unchanged.
- **A tenant whose amount a stranger decides never shares the platform store.** The plan's security
  tenant, with the ingress controller's access log, gets a store or a limit of its own in its step.
- **On an upgrade**, the platform store starts empty. EHOS's lines already in the applications'
  store stay there until its retention or its new limit drops them; nothing reads them through EHOS
  after the upgrade. The chart's README says how to read them until then.

### Consequences

- Good, because a flood from any number of workloads, or of well-formed requests to the console, no
  longer drops a day of EHOS's lines or of OpenBao's audit: the platform store drops its days only by its
  own size or its age.
- Good, because the collector's and the governance plane's credentials reach no more than before,
  and neither reaches a tenant other than `1` and `2` any longer.
- Good, because the collector and the governance plane's reads are unchanged.
- Good, because the applications' store no longer counts the node's disk, so its limit is the same
  on every server, and a test can set it small.
- Bad, because a compromised governance plane, or a pod of EHOS's own looping on an error, still
  decides how much tenant `2` gets: its own lines, and OpenBao's audit of what it asks OpenBao
  (D-115). About 2 GiB of compressed lines a day for two days pushes older days out of the platform
  store. Mitigation: the plan's step 1.4 limits what one pod writes, EHOS's pods included, and when
  `telemetry.destination` is set, D-225 sends EHOS's lines off the server as they are written.
- Bad, because a flood can still fill the node's disk on k3s, and then both stores turn read-only:
  EHOS's new lines are lost while the disk is full, though its older ones are kept. The
  applications' store keeps its last two days past its limit, and the platform store's 4 GiB now
  sits on the same disk. Mitigation: step 1.4 limits what one workload writes, and D-225's copy
  when a destination is set.
- Bad, because the decision protects what the stores keep, not the collection: one receiver and one
  memory limit read every pod's files before the lines are split by tenant, so a flood can delay
  EHOS's lines. Mitigation: the kubelet rotates each container's file by its own output, so EHOS's
  files are not rotated by a flood; steps 1.3 and 1.4 bound the rest.
- Bad, because a stranger can still make EHOS write to tenant `2`: a malformed request, a refused
  socket or join, and a refused input each log a warning or an error, from Bandit, Phoenix or EHOS,
  with no rate limit. So do vmauth's and the stores' own warnings when the applications' store fails,
  and EHOS's line for each call to a deprecated API path. Mitigation: the plan's step 1.4 limits
  what one pod writes;
  [#2560](https://github.com/EmpoweredHouse/eh-os/issues/2560) bounds these lines at their source.
- Bad, because an installation whose applications' store holds more than 8 GiB drops its oldest
  application days at the upgrade.
- Bad, because the console's logs no longer show each request. Mitigation: the plan's step 2.1
  keeps the ingress controller's access log, with the client's address, in the security tenant.
- Bad, because one more pod runs, with its memory (up to 512 MiB) and a volume that asks for 5 GiB
  of the node's disk. That is a request, not a cap: on k3s nothing holds the volume to it, and the
  store keeps its last two days whatever their size, as the shared disk's consequence above says.
- Bad, because for up to 7 days after the upgrade, EHOS's lines from before it are not shown by
  the console, `ehosctl` or the API. They stay in the applications' store, as exposed to a flood as
  before, until they age out; a person reads them with `kubectl port-forward`, as the README says.
- Bad, because a store's limit and its volume's size are two values to keep in step: past the
  volume, on a storage class that enforces its size, the store turns read-only when the volume is
  full.
- Neutral: vmauth stays the one pod every read and write passes through, as D-232 accepted. It
  holds no more than before.

### Confirmation

- The chart's tests (`deploy/charts/ehos/tests/telemetry_test.yaml`): the platform store's
  Deployment, volume, kept PersistentVolumeClaim, retention, byte limit, its keys and disabled
  paths, no `-httpAuth`, its network rule (vmauth only, no egress); the applications' store's byte
  limit and the refusal of the old percentage; vmauth's routes per user and tenant, each setting the
  tenant it forwards and removing `Authorization`; vmauth's network rule reaching both stores.
- `test/ehos_web/endpoint_test.exs`: a request and a socket's connection log at `:debug`.
- Cluster tests:
  - `test/cluster/telemetry_test.exs`: a line of EHOS's is kept in the platform store and not in
    the applications', and the reverse for an application's; a request naming another `ProjectID`,
    or both tenants, reads EHOS's tenant; tenants `0` and `3`, and none, are refused for both
    credentials; D-232's refusals of each path are made with a tenant a route has; requests to the
    console from anyone, well-formed, write no line to EHOS's tenant; the collector reaches neither store itself.
  - `test/cluster/telemetry_flood_test.exs`: one workload's flood lands in the applications' store
    alone, and EHOS's lines from before and during it are read through the API.
  - `test/cluster/telemetry_eviction_test.exs`, in the failover tier, since it upgrades the release:
    with the applications' store at 1 MiB, its days older than its last two are dropped while
    EHOS's line of the same day stays in the platform store.
  - `test/cluster/governance_egress_test.exs` and `ingress_controller_test.exs`: neither the
    governance plane nor the ingress controller reaches either store.
  - `test/cluster/telemetry_failover_test.exs` (FM-10) stops the platform store, which now holds the
    lines it reads.

## Pros and cons of the options

### A second store, chosen by the tenant in vmauth

- Good, because nothing outside the chart's proxy changes.
- Good, because vmauth also refuses every tenant but the two, which narrows both credentials.
- Bad, because which store holds a tenant is said in one place only, vmauth's routes, which the
  governance plane does not see.

### A second store, chosen by a path in vmauth

- Good, because the store a client reaches is named in the client's own configuration.
- Bad, because the collector's exporters and the governance plane's reads each change, and the
  tenant header still has to agree with the path, a second thing to keep in step.

### A second store behind a vmauth of its own

- Good, because a fault of one vmauth leaves the other store reachable.
- Bad, because it adds a pod, two credentials and their keys in a named Secret, with no reach that
  the shared vmauth does not already bound: the same collector and governance plane hold both.

### A second store on a volume whose size is enforced

- Good, because a full disk would no longer stop the platform store, only a full volume.
- Bad, because k3s's local-path enforces no size. Quotas need the node's filesystem set up outside
  the chart; a loop device needs a privileged step; a CSI driver with quotas is a large new part;
  an `emptyDir`'s `sizeLimit` evicts the pod and loses its data. Where a cluster's storage class
  enforces sizes, `telemetry.store.platform.storageClass` already gives the store such a volume.

### One store, a limit per workload

- Good, because it adds no pod.
- Bad, because many workloads, or a workload a compromised governance plane deploys (D-115), still
  push the oldest days of EHOS's out together with their own.

## More information

Decided under [#2443](https://github.com/EmpoweredHouse/eh-os/issues/2443), step 1.2 of the plan
[logs and audit as evidence](../plans/logs-and-audit-as-evidence.md). The disk limit was read in
VictoriaLogs v1.53.0's `lib/logstorage/storage.go` (`watchMaxDiskSpaceUsage`, `IsReadOnly`) and
`app/vlstorage/main.go`, and tried in a container: with a limit of 1 MiB, the two days older than
its last two were dropped within a minute. vmauth's matching was read in v1.158.0's
`app/vmauth/target_url.go` (`getURLPrefixAndHeaders`, `matchHeader`) and tried on 15 December 2026
in containers outside the cluster, with both images the chart pins: tenants `1` and `2` reached
their stores with `AccountID` and `ProjectID` set by the route, a request with both values reached
the platform store as tenant `2`, and tenants `0` and `3` were refused. The user chose, on 15
December 2026, to stop the console's request lines and to give the applications' store a limit in
bytes, after the red team. The red team's report is a comment on #2443.

Revisit if VictoriaLogs gains a limit per tenant, which would let one store do this, or when the
installation has more than one node and the stores move off the node's disk.
