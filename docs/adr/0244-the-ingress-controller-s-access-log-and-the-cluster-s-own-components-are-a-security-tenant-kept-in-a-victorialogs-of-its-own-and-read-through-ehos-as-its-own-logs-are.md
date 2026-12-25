---
status: accepted
date: 2026-12-16
decision-makers: [Emil]
consulted: [D-93, D-94, D-225, D-232, D-233]
---

# D-244 · The ingress controller's access log and the cluster's own components are a security tenant, kept in a VictoriaLogs of its own and read through EHOS as its own logs are

Amends [D-233](0233-ehos-s-own-lines-are-kept-in-a-victorialogs-of-their-own-behind-the-same-vmauth-which-sends-each-request-to-the-store-of-its-tenant.md):
vmauth's routes, which now know a third tenant and a third store.

*Amended by [D-264](0264-the-api-server-writes-who-changed-the-cluster-to-a-file-of-its-own-without-any-content-and-ehos-s-collector-keeps-a-fixed-set-of-its-fields-in-the-security-tenant.md) (accepted, 25 December 2026):* the security tenant also holds the API
server's audit log.

## In short

After a break-in, the company must know which address sent which request. Today the ingress
controller writes no line for a request, and the logs of the cluster's own parts are dropped.
After this decision, the ingress controller writes one line for each request, with the client's
address, the time, the path and the answer. These lines and the cluster's own logs go to a third
log store, the security store. A stranger decides how much the ingress controller writes, so the
security store has its own limit and cannot push EHOS's own lines out. A path can hold a token of
an application, so only the administrator reads these lines, where EHOS's own logs are read.

## Context and problem statement

[D-225](0225-an-installation-s-evidence-leaves-the-server-over-otlp-to-a-receiver-the-company-holds-its-security-logs-and-its-audit-record-as-log-lines.md)
names the ingress controller's access log, "the request, the client's address, the time", as
evidence. Today nothing writes it: the Traefik that ehos-tools' installer runs in `ehos-ingress`
(D-117) has its access log off. The collector's filter also drops every line of a namespace that is
neither EHOS's nor an environment's, so the lines of `kube-system`, `ehos-ingress`, `cnpg-system`
and `cert-manager` are lost ([#2313](https://github.com/EmpoweredHouse/eh-os/issues/2313)).

[D-233](0233-ehos-s-own-lines-are-kept-in-a-victorialogs-of-their-own-behind-the-same-vmauth-which-sends-each-request-to-the-store-of-its-tenant.md)
keeps EHOS's own lines in a store of their own, because VictoriaLogs drops whole days, for every
tenant of a store at once, once its data passes its limit. It decided that "a tenant whose amount a
stranger decides never shares the platform store", and left the security tenant's store to this
step. Every request from the internet writes an access line, so a stranger who sends requests
decides how much the security tenant gets.

The access line also needs a reader. EHOS reads its own lines through the governance plane's
credential, which vmauth lets select tenants `1` and `2` only
([D-232](0232-vmauth-in-front-of-the-log-store-lets-the-collector-only-write-and-the-governance-plane-only-read-and-no-pod-holds-the-key-that-detaches-a-day.md)).

## Decision drivers

1. **No line whose amount a stranger or an application decides pushes out one of EHOS's.**
2. **The access line names the client, not a proxy**, and carries no credential that the URL
   holds: a query string often does (a sign-in callback's `code`, a link's token).
3. **The protections of D-232 hold for the new lines**: insert only for the collector, select only
   for the governance plane, no client holds the keys to the administrative paths.
4. **A person reads the lines where they read EHOS's own**, without `kubectl port-forward`, and
   only a person who may read an application's data reads a line that can hold it
   ([D-102](0102-an-application-s-logs-are-read-through-a-role-of-their-own-bound-per-application-and-the-platform-operator-reads-only-ehos-s-own.md)).
5. **Few new parts on a small server** (D-94,
   [D-241](0241-each-pod-requests-what-ehos-measurably-uses-a-limit-caps-one-pod-k3s-keeps-memory-of-its-own-and-an-installation-needs-130-of-the-measured-peak.md)).

## Considered options

1. **A third VictoriaLogs for tenant `3`, the security tenant, behind the same vmauth**, with a
   limit of its own.
2. **Tenant `3` in the applications' store**, with no new store.
3. **The security sources in the platform store**, as part of tenant `2` or as a tenant of their
   own there.

## Decision outcome

Chosen option: **"A third VictoriaLogs for tenant `3`"**, because it is the only option that keeps
the access log, which strangers fill, from pushing out EHOS's own lines (driver 1), and an
application's flood from pushing out the access lines of a break-in. It reuses the store template,
the vmauth and the two credentials D-233 left (drivers 3 and 5).

- **The access log.** ehos-tools' installer turns Traefik's access log on, in JSON, on standard
  output, where the collector reads every pod's. Traefik writes one line for each HTTP request it
  routes, with `ClientHost` (the address the PROXY protocol header names, so the client's and not
  the loopback's, [#2470](https://github.com/EmpoweredHouse/eh-os/issues/2470)), `StartUTC`, `RequestMethod`, `RequestHost`, `RequestPath`,
  `DownstreamStatus` and `RouterName`. Its headers are dropped, as Traefik does by default, and so
  is the query string (`accessLog.fields.queryParameters.defaultMode: drop`, Traefik 3.7.3 and
  later). The collector also deletes what follows a `?` in `RequestPath` of a line from the ingress
  controller's namespace, should a later Traefik keep it. Traefik's own lines are JSON too.
- **The security tenant** holds the lines of the pods in `kube-system`, `ehos-ingress` (and the
  namespace `environments.ingressController` names, on a server switched from k3s's Traefik later),
  `cloudnativepgOperator.namespace` and cert-manager's namespace. Since [D-246](0246-ehos-s-own-lines-have-a-log-collector-of-their-own-on-each-node-and-the-applications-share-theirs-with-no-limit-per-workload.md), EHOS's own
  collector reads their files with a receiver of its own, into a pipeline of its own with no filter
  of EHOS's pods, and sends them, after its redaction, to tenant `3` with the stream fields `k8s.namespace.name` and `k8s.pod.name`; they
  are not EHOS's application, so they carry no `ehos.application`.
- **The security store** is a third VictoriaLogs, `telemetry-security-store`, made by the template
  of the other two: its own volume (3Gi), its own limit in bytes (`telemetry.store.security.maxSize`,
  2Gi), its own retention (7 days), the keys on its administrative paths, a network rule that
  admits vmauth alone and reaches nothing, and the platform's priority class.
- **vmauth routes tenant `3`** to the security store for both users: the collector may insert
  there, the governance plane may select there, nothing else. Each route sets the tenant it
  forwards, as D-233's do.
- **The collector's queues on the node's disk** count a third: the security tenant's exporter has
  its own queue, so a full queue of the applications' tenant drops none of its lines (D-238). The
  queues share the same bound: with D-246's two collectors, each is a fifth smaller than without
  the security queues, two ninths with a destination, whose security lines have a queue of their
  own there too, and EHOS's own lines ride out a shorter outage
  of their store.
- **The security store stops before the disk is full.** VictoriaLogs keeps its last two days
  whatever its limit, so within them a flood is bounded by nothing but the disk. The store takes
  no new line while its volume's filesystem has less free than
  `telemetry.store.security.minFreeDiskSpace`, 4Gi by default. On k3s's own storage class that
  filesystem is the node's disk, so a flood stops there, before the disk that the other stores and
  EHOS's databases share is full. A volume with a disk of its own never has 4Gi free at the default
  size, so the chart refuses a floor and a limit that together reach the volume's size on a class
  other than k3s's own: the one its claim has, or else the one named or the cluster's default.
  Rendered without the cluster, as by `helm template`, it cannot see the default class.
- **EHOS reads it as its own logs.** The collector marks each line of the tenant with the stream
  field `ehos.source: security`, which a reading is narrowed to beside the tenant. `Ehos.Telemetry`
  takes a third target, the security logs, with a right of its own,
  `ehos.security_telemetry.read` at the whole platform, which only the administrator's role holds:
  an access line's path can hold the token of an application's link, and the platform operator,
  who reads EHOS's own logs, reads no application's data (D-102). A reading is recorded as a
  `telemetry.read` with `"source": "security"`. The
  console shows them at `/installation/logs/security`, beside EHOS's own logs under the
  installation's tab Logs; the API at `GET /api/v1/platform/security-logs` and its `/tail`; and
  `ehosctl logs --security`
  ([EmpoweredHouse/ehos-tools#1681](https://github.com/EmpoweredHouse/ehos-tools/issues/1681)).

### Consequences

- Good, because an access line of a break-in stays as long as the security store's own size and
  age allow, whatever an application writes, and EHOS's own lines stay whatever a stranger sends.
- Good, because a person sees who reached an application, from which address and when, in the
  console, beside EHOS's own logs, and phase 3 of the plan has one tenant to send off the server.
- Good, because the cluster's own components, the database operator and the certificate manager
  among them, are no longer silent.
- Bad, because a stranger still decides how much the security store gets, and can push its older
  days out after two days of requests, or, within two days, fill the node's disk down to
  `minFreeDiskSpace`, after which the store keeps no new access line until there is room. Mitigation: the security store's limit is apart from the
  others; [D-229](0229-the-ingress-controller-holds-at-most-64-https-connections-from-one-client-address-and-280-from-all-together-so-no-number-of-addresses-can-take-it-out-of-memory.md)
  bounds the ingress controller's connections; phase 3 of the plan sends every access line off the
  server as it is written.
- Bad, because EHOS's own collector reads the security tenant's files beside EHOS's own
  ([D-246](0246-ehos-s-own-lines-have-a-log-collector-of-their-own-on-each-node-and-the-applications-share-theirs-with-no-limit-per-workload.md)),
  so a flood of requests shares its memory and CPU with EHOS's lines, OpenBao's audit among them:
  past its memory limiter's bound, both wait, and a line of EHOS's whose file the kubelet rotates
  away meanwhile is lost. A third collector would need memory the minimum server does not have.
  Mitigation: D-229 bounds the ingress controller's connections; the collector retries what its
  memory limiter refuses, with no time limit; the security tenant has a queue of its own, for its
  store and for the destination, so a full one drops none of EHOS's lines. Chosen after the merge
  with D-246, as the recommended option the user let go ahead; the user confirms it by merging.
- Bad, because a flood of requests also fills the node's file of the ingress controller's
  container log, about 1 KB a line, which the kubelet rotates at a fixed size. If the collector
  falls behind, the flood can rotate the lines of a break-in away before they are read. Mitigation:
  D-229 bounds the connections; the collector reads a rotated file until it is compressed (#430).
- Bad, because the console's own requests over HTTPS are not in the access log where the governance
  plane ends its TLS (`governance.ingress.tls.secretName`), as `ehosctl` installs it. That TLS
  passes through Traefik on a TCP router to the governance plane (D-117), Traefik writes an access
  line only for an HTTP request, such as one over plain HTTP, which the governance plane redirects,
  and since D-233 the console logs a request at `:debug`. Mitigation: the follow-up
  [#2639](https://github.com/EmpoweredHouse/eh-os/issues/2639); EHOS's audit record names
  every decision the console makes, with its principal.
- Bad, because a path can still hold a token, such as a link with a token in its path, and
  `RequestPath` keeps it in the store on the server and sends it to the destination the
  installation binds. Mitigation: only the administrator's role reads the store; the plan's step
  3.3 removes such tokens before a line leaves the server. Decided after the review of the pull
  request: reading the lines with the right that reads EHOS's own would have given them to the
  platform operator.
- Bad, because the access line is personal data: a client's address, kept 7 days. Mitigation: the
  company decides the retention (`telemetry.store.security.retention`) and who holds the right.
- Bad, because one more pod runs, with up to 512 MiB of memory, and a volume that asks for 3Gi of
  the node's disk, which k3s does not enforce, beside the other two stores. Its 64Mi request fits
  the minimum server of D-241 because the shared PostgreSQL instance requests 64Mi less, with 64MB
  of shared buffers as the trial instance has: decided by the user after the merge with D-246,
  over a larger minimum server, since a request does not keep the store from eviction during a
  flood anyway. A large application's database reads then reach the disk sooner.
- Bad, because the access log needs a newer `ehos_platform`: an installation gets it with the
  `ehosctl` that ships it, and has an empty security tenant, but for the cluster's own components,
  until then.
- Bad, because the first upgrade to the security tenant can lose its first lines. EHOS's collector
  and vmauth roll out side by side, and until the new vmauth is ready the old one answers 400 for
  tenant `3`, which the collector does not send again. What it loses is what the components wrote
  before then, which no version kept before; no line of the other tenants is touched. A Service that
  selects only the new vmauth would close the gap, for one rollout of each installation: not worth
  a part that stays.
- Bad, because a rollback to a version before the security tenant can lose security lines the
  collector had read and not yet sent. The older vmauth refuses tenant `3` for good while the newer
  collector still sends, and the older collector has no exporter for what is left in the queue. The
  lines the store took stay on its kept volume, and no line of the other tenants is touched.
  What is left in the queue stays on the node, past the retention too, until an upgrade sends it to
  the destination bound then, as D-246 says of its own rollback. Mitigation: roll back while the
  store, and the destination if there is one, are up and have taken every batch, so that the queues
  hold only the last lines.
- Bad, because the two collectors share the store's password, which D-246 accepted for EHOS's own
  lines, so a compromised applications' collector, the one that workloads reach, can also write false
  security lines or push the true ones out. It can read none, and change or delete none. Mitigation:
  the follow-up [#2809](https://github.com/EmpoweredHouse/eh-os/issues/2809) gives each collector a user
  of its own at vmauth, limited to its tenants.
- Bad, because `kube-system` writes its own lines into it, k3s's CoreDNS and metrics server among
  them, which take part of the security store's limit.
- Neutral: the platform store and the applications' store are unchanged.

### Confirmation

- The chart's tests (`deploy/charts/ehos/tests/telemetry_test.yaml` and
  `telemetry_security_test.yaml`): the security store's
  Deployment, volume, kept claim, retention, byte limit, keys and network rule; vmauth's routes for
  tenant `3` for each user and its network rule; EHOS's collector's receiver and pipeline for the
  four namespaces, none of it in the applications' collector, the query string deleted from an access line, and a third queue.
- `test/ehos/telemetry_test.exs` and the API's and console's tests: the security target reads
  tenant `3` with `ehos.security_telemetry.read`, is refused without it and to the platform operator, and is recorded.
- `test/cluster/telemetry_test.exs`: a request to an application is found in the security tenant,
  with the address that sent it, and without its query string; the governance plane's credential
  reads tenant `3` and the collector's only writes it.

## Pros and cons of the options

### A third store for tenant `3`

- Good, because neither EHOS's lines nor the access lines share a limit with what an application
  or a stranger fills.
- Bad, because it is a third store to run and to size.

### Tenant `3` in the applications' store

- Good, because it adds no pod.
- Bad, because an application that writes enough for two days pushes out the access lines of a
  break-in, which is the evidence an investigation needs first. A compromised application, or a
  workload a compromised governance plane deploys, can do it on purpose (D-115).

### The security sources in the platform store

- Good, because it adds no pod, and a person reads them beside EHOS's own lines.
- Bad, because a stranger then decides how much the platform store gets, which D-233 rules out.

## More information

Decided under [#2313](https://github.com/EmpoweredHouse/eh-os/issues/2313), step 2.1 of the plan
[logs and audit as evidence](../plans/logs-and-audit-as-evidence.md), and accepted by the user on
16 December 2026. Traefik's access log options
were read in the values of the Traefik chart that ehos-tools pins (42.0.0, `accessLog`), and its
TCP routers write no access line. The red team of D-233 covers the stores' shape; this record adds
a store of the same shape and no new credential, so it had none of its own.

Revisit when VictoriaLogs gains a limit per tenant, which would let one store keep the three, or
when Traefik writes an access line for a TCP connection.
