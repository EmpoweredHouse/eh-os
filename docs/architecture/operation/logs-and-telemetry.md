# Logs and telemetry

<!-- generated: concept logs-and-telemetry -->

**Maturity:** [Built](../../evidence/stage-15.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-93](../../adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md), [D-94](../../adr/0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md), [D-96](../../adr/0096-the-log-collector-keeps-its-read-offsets-in-a-directory-on-the-node-handed-to-it-by-a-step-that-may-only-chown.md), [D-97](../../adr/0097-the-api-follows-logs-as-server-sent-events-each-tail-checked-again-every-fifteen-seconds-and-ended-after-an-hour.md), [D-102](../../adr/0102-an-application-s-logs-are-read-through-a-role-of-their-own-bound-per-application-and-the-platform-operator-reads-only-ehos-s-own.md), [D-225](../../adr/0225-an-installation-s-evidence-leaves-the-server-over-otlp-to-a-receiver-the-company-holds-its-security-logs-and-its-audit-record-as-log-lines.md), [D-232](../../adr/0232-vmauth-in-front-of-the-log-store-lets-the-collector-only-write-and-the-governance-plane-only-read-and-no-pod-holds-the-key-that-detaches-a-day.md), [D-233](../../adr/0233-ehos-s-own-lines-are-kept-in-a-victorialogs-of-their-own-behind-the-same-vmauth-which-sends-each-request-to-the-store-of-its-tenant.md), [D-238](../../adr/0238-the-log-collector-keeps-the-lines-it-has-not-sent-in-a-queue-on-the-node-s-disk-bounded-in-bytes-and-a-line-a-full-queue-drops-is-counted-and-logged-by-the-operator.md), [D-244](../../adr/0244-the-ingress-controller-s-access-log-and-the-cluster-s-own-components-are-a-security-tenant-kept-in-a-victorialogs-of-its-own-and-read-through-ehos-as-its-own-logs-are.md), [D-245](../../adr/0245-the-server-writes-its-ssh-sudo-and-k3s-lines-to-a-file-of-ehos-s-own-through-rsyslog-and-ehos-s-collector-reads-it-into-the-security-tenant.md), [D-246](../../adr/0246-ehos-s-own-lines-have-a-log-collector-of-their-own-on-each-node-and-the-applications-share-theirs-with-no-limit-per-workload.md), [D-252](../../adr/0252-the-log-collector-cuts-a-record-to-what-the-store-takes-whole-and-marks-it-rather-than-letting-the-store-drop-it.md), [D-263](../../adr/0263-the-governance-plane-mails-the-platform-s-administrators-when-it-restarted-outside-an-upgrade-and-when-it-refuses-callers-in-number.md), [D-264](../../adr/0264-the-api-server-writes-who-changed-the-cluster-to-a-file-of-its-own-without-any-content-and-ehos-s-collector-keeps-a-fixed-set-of-its-fields-in-the-security-tenant.md), [D-267](../../adr/0267-a-person-changes-at-most-100-roles-a-day-through-one-application-and-the-platform-s-administrators-are-mailed-when-many-change.md)

<!-- /generated -->

What every workload writes to its standard output is collected, kept in the installation for a
while, and read through EHOS by people who may, one application in one environment at a time
([D-93](../../adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md)). So is what the ingress controller and the cluster's own components write:
who reached the installation, and what the cluster did, read by the platform's administrator
([D-244](../../adr/0244-the-ingress-controller-s-access-log-and-the-cluster-s-own-components-are-a-security-tenant-kept-in-a-victorialogs-of-its-own-and-read-through-ehos-as-its-own-logs-are.md)). The server's own lines for SSH, sudo and k3s are kept with them
([D-245](../../adr/0245-the-server-writes-its-ssh-sudo-and-k3s-lines-to-a-file-of-ehos-s-own-through-rsyslog-and-ehos-s-collector-reads-it-into-the-security-tenant.md)), and so is
the cluster's audit log, who changed what in the cluster ([D-264](../../adr/0264-the-api-server-writes-who-changed-the-cluster-to-a-file-of-its-own-without-any-content-and-ehos-s-collector-keeps-a-fixed-set-of-its-fields-in-the-security-tenant.md)). These are log lines, kept apart from an application's own log of events, which this
page does not cover.

## Collected

Two **log collectors** run on every node ([D-246](../../adr/0246-ehos-s-own-lines-have-a-log-collector-of-their-own-on-each-node-and-the-applications-share-theirs-with-no-limit-per-workload.md)). The applications'
collector reads each environment's workloads' standard output and error from the node's own files,
takes log lines a workload sends to it, and takes traces when a destination for them is bound. It
also reads the lines of each application's [egress proxy](hosts-outside.md), which are the
application's lines, in the environment that the proxy serves.
EHOS's collector reads the files of EHOS's namespace and, into a pipeline of their own, those of
the ingress controller and the cluster's own components, and takes nothing a workload sends. It
also reads one file that the server itself writes, through a pipeline of its own: the lines of SSH,
sudo and k3s, which rsyslog, the system's own log program, copies there from the system's journal.
The collector removes the arguments and the variables of a sudo command before the line leaves the
server, and keeps who ran it, when and which program ([D-245](../../adr/0245-the-server-writes-its-ssh-sudo-and-k3s-lines-to-a-file-of-ehos-s-own-through-rsyslog-and-ehos-s-collector-reads-it-into-the-security-tenant.md)).

EHOS's collector reads a second file of the server's: **the cluster's audit log**, which the
Kubernetes API server writes ([D-264](../../adr/0264-the-api-server-writes-who-changed-the-cluster-to-a-file-of-its-own-without-any-content-and-ehos-s-collector-keeps-a-fixed-set-of-its-fields-in-the-security-tenant.md)). It has a line for each
request for a Secret, each way into a pod and each other change of the cluster, whoever asks, and for
what else a person does. It leaves out what the cluster's components write all the time, such as
leases, events and most states. A line says who asked, for which object, when, from which address and how it ended. The API server
writes no body of a request, and no answer to a change of a Secret whose content it read, since
a refusal can quote the value. The collector passes on only the fields it knows. It drops a URL's query and the arguments of
a command run in a pod, and keeps the program.

Each collector has its own memory and queues, so a workload that floods the applications' collector, or has it
killed, does not stop EHOS's collector. Each collector works out which application, environment and image a line belongs to from the
labels of the pod it came from and of its namespace, never from what the line says: a
key a workload sets that would claim otherwise is dropped, and only the operator and Kubernetes' own
controllers may set those labels ([D-93](../../adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md)). Keys shaped like credentials are dropped on the way;
what an application writes beyond known shapes is the application's to keep out.

A store refuses a whole line whose field name is too long, that has too many fields, or that is too
large. So each collector cuts a line before it sends it: it drops the keys too long for the store,
keeps a limited number of fields, and shortens the body and each value. A cut line carries a mark
that no workload can set; nobody is told of a cut beyond it, and EHOS offers no search by the mark
(#2719). A workload can still lose its own line whole on purpose, a long line is still stored in
pieces, each as raw text, and a very wide line still holds a collector's CPU for long
([D-252](../../adr/0252-the-log-collector-cuts-a-record-to-what-the-store-takes-whole-and-marks-it-rather-than-letting-the-store-drop-it.md), #2655, #2657, #2717).

Nothing a workload does waits for a collector. Each collector keeps the lines it has not sent in
a queue on the node's disk, one for each destination, bounded in size. It tries again for as long
as a destination is down. The queue outlives a restart of the collector and an outage of any
length. The collector counts each line that a full queue drops, or that its destination refuses for
good. The operator writes each count to EHOS's own logs ([D-238](../../adr/0238-the-log-collector-keeps-the-lines-it-has-not-sent-in-a-queue-on-the-node-s-disk-bounded-in-bytes-and-a-line-a-full-queue-drops-is-counted-and-logged-by-the-operator.md)).

## Kept

Three **log stores**, all VictoriaLogs, keep lines inside the installation for a set number of days,
fewer when a store reaches its own limit in bytes. Each keeps one tenant
([D-94](../../adr/0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md), [D-233](../../adr/0233-ehos-s-own-lines-are-kept-in-a-victorialogs-of-their-own-behind-the-same-vmauth-which-sends-each-request-to-the-store-of-its-tenant.md), [D-244](../../adr/0244-the-ingress-controller-s-access-log-and-the-cluster-s-own-components-are-a-security-tenant-kept-in-a-victorialogs-of-its-own-and-read-through-ehos-as-its-own-logs-are.md)):

- **the applications' store** keeps the applications' tenant, one stream per application and
  environment;
- **the platform store** keeps EHOS's own tenant: every pod in EHOS's namespace, the governance
  plane, the operator, OpenBao and EHOS's database among them;
- **the security store** keeps the security tenant: the ingress controller's access log, a line for
  each HTTP request to an application with the address it came from, and the lines of the cluster's
  own components, the controllers the installation brings among them, the server's own lines for
  SSH, sudo and k3s, and the cluster's audit log, both under the name of the node.

A store drops its oldest days when its own data passes its limit, so neither the applications'
lines nor a stranger's requests push EHOS's lines out. The console writes no line for each well-formed request or connection, so
such requests do not fill the platform store either.

The database instances that hold applications' data are not collected. An access line keeps the
request's path, and no query string, where a sign-in's code would be, header or cookie; the ingress
controller leaves them out and the collector drops a query string a later version would keep. A
credential inside the path itself stays ([D-244](../../adr/0244-the-ingress-controller-s-access-log-and-the-cluster-s-own-components-are-a-security-tenant-kept-in-a-victorialogs-of-its-own-and-read-through-ehos-as-its-own-logs-are.md)). Traces are kept only by the destination the installation binds, when it binds one; the log store
keeps none.

## Read

Only through EHOS: its console, its API and `ehosctl logs`. The **log store's proxy**, vmauth,
stands in front of the three stores, and nothing else reaches them: each store's network rule admits
the proxy alone ([the chart's tests](../../../deploy/charts/ehos/tests/telemetry_test.yaml)). The proxy lets the collector only
write and the governance plane only read, each with a password of its own, and sends each request
to the store of the tenant it names; a request that names another tenant, or none, is refused
([D-233](../../adr/0233-ehos-s-own-lines-are-kept-in-a-victorialogs-of-their-own-behind-the-same-vmauth-which-sends-each-request-to-the-store-of-its-tenant.md)). A store's paths that take a
day out of every query, merge, flush or delete need a key that only the stores hold
([D-232](../../adr/0232-vmauth-in-front-of-the-log-store-lets-the-collector-only-write-and-the-governance-plane-only-read-and-no-pod-holds-the-key-that-detaches-a-day.md)).

- **An application's logs** need `ehos.telemetry.read` on that application in that environment. The
  application's administrators and the administrator of the whole platform hold it, and the log
  reader role, which gives nothing else
  ([D-102](../../adr/0102-an-application-s-logs-are-read-through-a-role-of-their-own-bound-per-application-and-the-platform-operator-reads-only-ehos-s-own.md)).
- **EHOS's own logs** need `ehos.platform_telemetry.read` for the whole platform: the
  administrator of the whole platform and the platform operator role hold it.
- **The security logs** need `ehos.security_telemetry.read` for the whole platform, which only
  the administrator of the whole platform holds: an access line's path can hold the token of an
  application's link, which the platform operator, who reads no application's data, must not see
  ([D-244](../../adr/0244-the-ingress-controller-s-access-log-and-the-cluster-s-own-components-are-a-security-tenant-kept-in-a-victorialogs-of-its-own-and-read-through-ehos-as-its-own-logs-are.md)).

Each query is narrowed to the one stream it is allowed, by a filter EHOS adds from the scope it
checked. Every read by a person is recorded, allowed or refused, without the lines. Following logs as they
arrive is checked again while it lasts; it ends after an hour, and through the API when the
credential it was opened with expires ([D-97](../../adr/0097-the-api-follows-logs-as-server-sent-events-each-tail-checked-again-every-fifteen-seconds-and-ended-after-an-hour.md)).

## What it does not protect against

- **The separation is a filter, not a wall.** EHOS chooses the filter, so a compromised governance
  plane reads every application's logs.
- **The collector writes any line**, to any application's logs and to EHOS's own, attributed as it
  likes and dated on any day the store keeps, and every workload reaches the collector. It cannot
  read the store
  ([D-232](../../adr/0232-vmauth-in-front-of-the-log-store-lets-the-collector-only-write-and-the-governance-plane-only-read-and-no-pod-holds-the-key-that-detaches-a-day.md)).
- **A line is pushed out by volume within its own store.** A workload that logs a lot pushes the
  oldest days of the other applications out. Whatever writes to EHOS's tenant, a compromised
  governance plane or a pod of EHOS's looping on an error, pushes out EHOS's older lines and
  OpenBao's audit. A stranger's malformed or refused requests to the console each still write a
  line there ([#2560](https://github.com/EmpoweredHouse/eh-os/issues/2560),
  [D-233](../../adr/0233-ehos-s-own-lines-are-kept-in-a-victorialogs-of-their-own-behind-the-same-vmauth-which-sends-each-request-to-the-store-of-its-tenant.md)).
- **A stranger slows EHOS's collector.** EHOS's collector reads the access log beside EHOS's own
  files, so a flood of requests shares its memory and CPU with EHOS's lines: they wait while it
  catches up, and a line whose file rotates away meanwhile is lost. The security lines have queues
  of their own, so they push none of EHOS's lines out of a queue
  ([D-244](../../adr/0244-the-ingress-controller-s-access-log-and-the-cluster-s-own-components-are-a-security-tenant-kept-in-a-victorialogs-of-its-own-and-read-through-ehos-as-its-own-logs-are.md)).
- **A stranger fills the security store.** Anyone who reaches the installation writes an access
  line with each request, so a flood of requests pushes the oldest access lines and the cluster's
  lines out of that store, and rotates the node's files of the ingress controller's output faster
  than the collector may read them. The store keeps its last two days whatever its limit, so it
  stops taking lines while its volume's filesystem, the node's disk on k3s's own storage class, has
  less than a set amount free, before the disk the databases share is full; then no new access line is kept ([D-244](../../adr/0244-the-ingress-controller-s-access-log-and-the-cluster-s-own-components-are-a-security-tenant-kept-in-a-victorialogs-of-its-own-and-read-through-ehos-as-its-own-logs-are.md)).
- **Nobody is told when a server's own lines stop.** They depend on three files that a new server
  gets at its first boot and that a person adds to an older one, and on rsyslog. A server without
  them, or one where rsyslog stopped, sends no line of SSH, sudo or k3s, and EHOS does not say so
  ([#2844](https://github.com/EmpoweredHouse/eh-os/issues/2844),
  [D-245](../../adr/0245-the-server-writes-its-ssh-sudo-and-k3s-lines-to-a-file-of-ehos-s-own-through-rsyslog-and-ehos-s-collector-reads-it-into-the-security-tenant.md)).
- **The server's lines show what the server said.** A person with a shell on the server can write a
  line under the name of SSH, and a person with root can stop the lines. A command that runs in a
  shell opened through sudo leaves no line of its own, and a password typed in place of a user's
  name is kept. These lines share the security store, so a flood of requests can push them out of it
  ([D-245](../../adr/0245-the-server-writes-its-ssh-sudo-and-k3s-lines-to-a-file-of-ehos-s-own-through-rsyslog-and-ehos-s-collector-reads-it-into-the-security-tenant.md)).
- **The cluster's audit log shows who signed in, not always a person.** An act with k3s's own admin
  file is under the name of that file, whoever used it. What a component or a workload reads leaves no
  line, refused or not, except a Secret, a token and a way into a pod. A change of a Secret has a line without the value, and
  without the outcome unless it is refused before its content is read. A person with
  root can change what is recorded or stop it, and what never passes the API server is not there
  ([D-264](../../adr/0264-the-api-server-writes-who-changed-the-cluster-to-a-file-of-its-own-without-any-content-and-ehos-s-collector-keeps-a-fixed-set-of-its-fields-in-the-security-tenant.md)).
- **A flood of long requests pushes the audit log off the server.** Whoever reaches the API server,
  the governance plane among them, can fill its files in less than a second, and a line that the
  collector did not read yet is lost ([#2938](https://github.com/EmpoweredHouse/eh-os/issues/2938)).
- **An older server has no audit log** until its administrator adds it by hand
  ([ehos-tools#1810](https://github.com/EmpoweredHouse/ehos-tools/issues/1810)), and EHOS does not say so
  ([#2844](https://github.com/EmpoweredHouse/eh-os/issues/2844)).
- **The console's own requests over HTTPS are not in the access log** where the governance plane
  ends the console's TLS. The ingress controller passes them on without reading them, so it writes no
  line for them. It writes one for a request over plain HTTP, which is only redirected, and for each
  request where a proxy in front ends TLS
  ([#2639](https://github.com/EmpoweredHouse/eh-os/issues/2639)).
- **A token in a path is kept.** A link that carries a token in its path, not in its query string,
  keeps it in the security store for as long as the store keeps the line, and sends it to the
  destination the installation binds; whoever reads the security logs can use it
  ([D-244](../../adr/0244-the-ingress-controller-s-access-log-and-the-cluster-s-own-components-are-a-security-tenant-kept-in-a-victorialogs-of-its-own-and-read-through-ehos-as-its-own-logs-are.md)).
- **The stores share the node's disk.** A flood that fills it turns every store read-only: new lines
  are lost while it is full, though the lines kept stay
  ([D-233](../../adr/0233-ehos-s-own-lines-are-kept-in-a-victorialogs-of-their-own-behind-the-same-vmauth-which-sends-each-request-to-the-store-of-its-tenant.md)).
- **The proxy holds both passwords.** Compromised, it reads and writes every tenant, though it
  holds no key to the stores' administrative paths
  ([D-232](../../adr/0232-vmauth-in-front-of-the-log-store-lets-the-collector-only-write-and-the-governance-plane-only-read-and-no-pod-holds-the-key-that-detaches-a-day.md)).
- **Plain HTTP inside the installation.** Workloads send to the collector, and the collector and the
  governance plane reach the store through its proxy, without TLS ([certificates](certificates.md#what-is-not-tls)).
- **One workload can crowd the other applications out**: the applications share their collector,
  its memory and its queue, which is not rationed. A workload that writes or sends a lot delays the
  others' lines, and while the store is down pushes them out of the queue ([D-246](../../adr/0246-ehos-s-own-lines-have-a-log-collector-of-their-own-on-each-node-and-the-applications-share-theirs-with-no-limit-per-workload.md)).
- **EHOS's collector is apart in memory and queues, not in everything.** It shares the node's CPU
  and disk with the workloads, and reads every pod of EHOS's namespace in one receiver, so an
  application that makes EHOS log at its rate delays OpenBao's audit. Both collectors hold the
  same password to the store's proxy, so the applications' collector can write lines as EHOS's
  ([D-246](../../adr/0246-ehos-s-own-lines-have-a-log-collector-of-their-own-on-each-node-and-the-applications-share-theirs-with-no-limit-per-workload.md)).
- **Some lines are lost uncounted.** A collector killed, evicted or cut from power loses the few
  requests it was handing to its queues. A queue it cannot read again is set aside whole. A
  destination that takes a request but refuses some of its lines, a partial success, has them
  logged by the collector and not counted, and so is a record larger than one batch of a queue.
  A credential the store or the destination refuses
  empties the queue into counted drops ([D-238](../../adr/0238-the-log-collector-keeps-the-lines-it-has-not-sent-in-a-queue-on-the-node-s-disk-bounded-in-bytes-and-a-line-a-full-queue-drops-is-counted-and-logged-by-the-operator.md)).
- **A new destination gets the old one's backlog.** The lines still queued on the nodes' disks
  for the destination the installation bound before go to the one it binds next, which may belong
  to another organisation ([#2581](https://github.com/EmpoweredHouse/eh-os/issues/2581)).
- **Nobody is told while the console is down.** The governance plane mails the platform's
  administrators when it restarted outside an upgrade, when an installation refuses callers in
  number, and when many roles change through an application
  ([D-267](../../adr/0267-a-person-changes-at-most-100-roles-a-day-through-one-application-and-the-platform-s-administrators-are-mailed-when-many-change.md)),
  at most one mail of each kind in an hour, and writes a line in its log each time
  ([D-263](../../adr/0263-the-governance-plane-mails-the-platform-s-administrators-when-it-restarted-outside-an-upgrade-and-when-it-refuses-callers-in-number.md)).
  It is the watched part that tells, so one that does not start again tells nobody: a check of the
  console's address from outside the server does. Without mail there is only the line, and without
  the security logs the connections the ingress controller refused are not counted. Each server
  counts only its own refusals.
- **Evidence is not yet kept off the server.** The target is that the lines an investigation needs,
  EHOS's own, OpenBao's audit, the ingress controller's requests, the API server's actions and the
  server's own logs, are evidence, sent to a receiver for evidence the company holds
  ([D-225](../../adr/0225-an-installation-s-evidence-leaves-the-server-over-otlp-to-a-receiver-the-company-holds-its-security-logs-and-its-audit-record-as-log-lines.md)). Today they leave only when the installation binds a destination.

## Where the detail is

The calls and their refusals: [refusals.md](../../refusals.md), and `ehosctl logs` in
[ehosctl.md](../../ehosctl.md). The collector, the store and their settings: the chart's
[README](../../../deploy/charts/ehos/README.md).

Part of [Operation](../operation.md).
