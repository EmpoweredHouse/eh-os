# Logs and audit as evidence

Status: planned · 2026-12-15 · target branch `main`

## In short

After a break-in, the company that owns an installation must say who did what, from where and
when. An operator of critical infrastructure must do this by law. Today the traces stay on the
server, where a person with root can delete them. Some traces are not kept at all, such as who
logged in over SSH. One application that writes a lot can also push older lines out. This work
stops the silent loss of lines and collects the missing traces. It sends the evidence at once to a
log service of the company, which the administrators of the server do not control. The company
can then explain an incident, and see when a line is missing or changed.

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the step's issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything
this plan opens goes under the
[Logs and audit as evidence milestone](https://github.com/EmpoweredHouse/eh-os/milestone/36). The
plan runs beside the stages. It builds
[D-225](../adr/0225-an-installation-s-evidence-leaves-the-server-over-otlp-to-a-receiver-the-company-holds-its-security-logs-and-its-audit-record-as-log-lines.md),
accepted on 14 December 2026 under [#2447](https://github.com/EmpoweredHouse/eh-os/issues/2447).
A step with no issue yet gets one from the "Stage step" template when it starts.

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The decision | ☑ | D-225, in [#2457](https://github.com/EmpoweredHouse/eh-os/pull/2457) |
| 1.1 · The log store's credentials split | ☑ | [#560](https://github.com/EmpoweredHouse/eh-os/issues/560), D-232, in [#2553](https://github.com/EmpoweredHouse/eh-os/pull/2553) |
| 1.2 · EHOS's own lines on a store of their own | ☑ | [#2443](https://github.com/EmpoweredHouse/eh-os/issues/2443), D-233, in [#2561](https://github.com/EmpoweredHouse/eh-os/pull/2561) |
| 1.3 · The collector's queue on the node's disk | ☑ | [#450](https://github.com/EmpoweredHouse/eh-os/issues/450), D-238, in [#2566](https://github.com/EmpoweredHouse/eh-os/pull/2566) |
| 1.4 · A limit per workload in the collector | ☑ | [#458](https://github.com/EmpoweredHouse/eh-os/issues/458), [#2641](https://github.com/EmpoweredHouse/eh-os/pull/2641) |
| 1.5 · A `/tmp` of its own for `migrate` | ☑ | [#2445](https://github.com/EmpoweredHouse/eh-os/issues/2445), in [#2637](https://github.com/EmpoweredHouse/eh-os/pull/2637) |
| 2.1 · The ingress controller's access log and the security tenant | ☑ | [#2313](https://github.com/EmpoweredHouse/eh-os/issues/2313), D-244, in [#2642](https://github.com/EmpoweredHouse/eh-os/pull/2642) |
| 2.2 · The server's own lines: SSH, sudo, k3s | ☑ | [#2313](https://github.com/EmpoweredHouse/eh-os/issues/2313), D-245, in [#2847](https://github.com/EmpoweredHouse/eh-os/pull/2847) |
| 2.3 · The API server's audit log | ☑ | [#561](https://github.com/EmpoweredHouse/eh-os/issues/561), D-264, in [#2939](https://github.com/EmpoweredHouse/eh-os/pull/2939) |
| 2.4 · A change of rights outside EHOS leaves a trace | ☑ | [#2442](https://github.com/EmpoweredHouse/eh-os/issues/2442), D-266, in [#2975](https://github.com/EmpoweredHouse/eh-os/pull/2975) |
| 3.1 · Google Cloud accepts the collector's OTLP | ☐ | [#2444](https://github.com/EmpoweredHouse/eh-os/issues/2444) |
| 3.2 · The audit record as chained log lines | ☐ | — |
| 3.3 · The endpoint for evidence in the chart | ☐ | [#2444](https://github.com/EmpoweredHouse/eh-os/issues/2444) |
| 3.4 · The console, `ehosctl` and the guide | ☐ | — |
| 4 · The closing test, the run on Kestrow, the architecture | ☐ | [#2450](https://github.com/EmpoweredHouse/eh-os/issues/2450) |

**Current:** steps 1.1 and 1.2 are done (15 December 2026): vmauth in front of the stores, D-232 accepted; EHOS's own lines and OpenBao's audit on a store of their own, D-233 accepted. Step 1.3 is done (16 December 2026): the collector keeps its unsent lines in a queue on the node's disk, bounded in bytes, and the operator counts and logs the lines it drops, D-238 accepted. Step 1.5 is done (17 December 2026): the migrations have a `/tmp` of their own and write no crash dump. Step 1.4 is done (17 December 2026): EHOS's own lines have a collector of their own on each node, which shares no process, memory limit or queue with the applications', D-246 accepted. [#2605](https://github.com/EmpoweredHouse/eh-os/issues/2605) is done (20 December 2026): each collector cuts a line the store would refuse whole, and marks it, D-252 accepted ([#2718](https://github.com/EmpoweredHouse/eh-os/pull/2718)). Step 2.1 is done (22 December 2026): the ingress controller's access log and the cluster's own components are a security tenant with a store of its own, D-244 accepted. Step 2.2 is done (23 December 2026): a new server writes its SSH, sudo and k3s lines to a file, and EHOS's own collector keeps them in the security tenant without sudo's arguments, D-245 accepted. Step 2.3 is done (25 December 2026): a new server's API server writes who changed the cluster to a file, and EHOS's own collector keeps a fixed set of its fields in the security tenant, D-264 accepted. A server that runs gets it by the steps in `docs/INSTALLING.md`, until [ehos-tools#1810](https://github.com/EmpoweredHouse/ehos-tools/issues/1810) has `ehosctl upgrade` do them. Step 2.4 is done (29 December 2026): the database keeps a trace of each change of rights, and writes a row in the audit record for a change that came with no decision of EHOS, D-266 accepted. Phase 2 is done.

**Next:** phase 3, whose first step is 3.1. Beside it, [ehos-tools#1810](https://github.com/EmpoweredHouse/ehos-tools/issues/1810) writes the files of D-245 and D-264 on a server that runs, and [#2938](https://github.com/EmpoweredHouse/eh-os/issues/2938) decides what a flood of long requests may push out of the audit log's files.

Phases 1 and 2 can run beside each other. Inside each, the steps are independent, except where
two touch the same file: 1.1 and 1.2 both change the store's template, and 1.3 and 1.4 the
collector's configuration, so each pair runs one after the other. Phase 3 needs step 1.3, since an
audit line must survive a restart of the collector, and steps 2.1 and 2.2 for the sources it
routes. Step 3.1 is first in phase 3; 3.2 and 3.3 can then run beside each other; 3.4 needs both.
Phase 4 needs all the others.

## Outcome

After an incident or a break-in, the company that owns an installation can explain what happened
from evidence it holds off the server: the address a request came from, the person behind an
action through EHOS and through `kubectl`, and when each occurred. A gap, a change or a stop in the
copy of the audit record shows at the company's receiver. A flood from one workload or an outage
of the store does not silently remove EHOS's own logs or OpenBao's audit. No credential that a pod
holds can remove evidence from the store on the server.

## Judge

The closing test, [#2450](https://github.com/EmpoweredHouse/eh-os/issues/2450), in two parts:

1. **A test in CI's Cluster job**, which the assistant writes and CI runs. The receiver is an OTLP
   collector in a container on the runner, outside the k3d cluster, over https with a CA the test
   makes, since the chart refuses a receiver in the cluster or over http (D-225).
2. **A run on the Kestrow installation**, on GCP, with Google Cloud Logging in a temporary project
   of its own as the receiver. The user, or the assistant with the user's access, starts it. Its
   record goes to `docs/evidence/`. When the record is written, the temporary project is deleted.

## Expected

- **The source of a request.** The copy at the receiver names the client address of a request that
  reached an application.
- **Who did what.** An action through EHOS and an action through `kubectl` each name the person who
  did it. For `kubectl`, the name is the one in the administrator's own certificate (D-199).
- **A gap or a change shows.** A missing audit line, a changed hash and a silent heartbeat are found
  at the receiver. A row deleted from the database shows when its rows, with their hashes from
  `ehosctl`, are compared with the copy.
- **A change of rights outside EHOS shows.** A role binding written in the database with no audit
  row is found by the check of step 2.4.
- **A flood evicts nothing.** EHOS's own logs and OpenBao's audit stay in the store while one
  workload writes as much as it can.
- **Who reached the server.** An SSH login and a sudo command on the server itself name the person's
  user and the time in the copy, and the command's arguments are not there. This is the first run of
  D-245's path on a real server.
- **An outage loses nothing silently.** With the store or the receiver down for 10 minutes, no line
  is lost, or each lost line is counted where a person sees it.
- **A leaked credential cannot delete.** The collector's and the governance plane's credentials
  cannot delete lines, detach a partition or change retention, in the store or at the receiver.

No row of `docs/TESTING.md`, "What closes each stage", fits: the plan runs beside the stages.

## Decisions

| # | Decision | Choice | Rejected, and why |
| --- | --- | --- | --- |
| 1 | Backups of the databases | Not in this plan. #249, #256 and #2312 leave the milestone for Hardening | Backups with a tried restore, or also EHOS's database on Cloud SQL: D-225 already gives the audit record a copy off the server, and recovery from a lost disk is a different goal, with a record of its own (the user, 15 December 2026) |
| 2 | Protection of the audit record against a compromised EHOS | Only a change of rights outside EHOS (#2442) stays. Forged rows (#571) and migrations as the owner (#569) leave for Hardening, with the outbox (#2448) and the seals (#2449) | All three: they need a key EHOS does not hold, which D-225 deferred. None: the audit record would miss exactly the moment a person gives themselves rights (the user, 15 December 2026) |
| 3 | The receiver for the run on a real installation | Google Cloud Logging, from the Kestrow installation on GCP | Grafana Cloud: it takes OTLP with a static key, but Kestrow already runs on GCP (the user, 15 December 2026) |
| 4 | Where the receiver lives during the run | A temporary GCP project of its own, a service account that may only write logs, the shortest retention and no retention lock. The project is deleted after the run | The server's own project: the run would show what the guide tells a company not to do. A locked retention: it cannot be undone and would keep the project and its cost (the user, 15 December 2026) |
| 5 | The receiver in CI's Cluster test | A collector in a container outside the k3d cluster, over https with a CA the test makes | A value that lets the chart accept a receiver in the cluster: a switch that exists only for a test weakens D-225's refusal |
| 6 | The server's own lines | The server's rsyslog writes them to a file that EHOS's collector reads (D-245), since the collector's contrib image has no `journalctl` | An image of the collector with `journalctl`, built and scanned by EHOS; Ubuntu's own `auth.log`, which needs a mount of all of `/var/log`; a second agent on the node (the user, 17 and 23 December 2026) |

## Red team

Skipped: decisions 1 to 4 choose the scope and the test receiver, and each is undone in a day by
moving issues or a project. The decisions that cost more, such as vmauth in front of the store
(step 1.1) and the queue on the node's disk (step 1.3), each get a record and its red team in
their step.

## Current state

- The collector: `deploy/charts/ehos/files/telemetry/collector.yaml`, rendered by
  `deploy/charts/ehos/templates/telemetry-collector.yaml`. Its exporters keep a queue of 20 in
  memory, behind a `batch` processor. Its own metrics are off (`level: none`). Its state is a
  hostPath on the node, `/var/lib/ehos/<name>`. `telemetry.destination` sends every line and span
  to one OTLP endpoint with a static `Authorization` header.
- The store: `deploy/charts/ehos/templates/telemetry-store.yaml`. VictoriaLogs v1.53.0, one volume
  of 10Gi, `-retention.maxDiskUsagePercent=80`, 7 days. One password, `-httpAuth.*`, which the
  collector and the governance plane both hold. No `-partitionManageAuthKey`,
  `-forceMergeAuthKey` or `-forceFlushAuthKey`, so the same password can detach a partition.
- OpenBao's audit device writes to stdout (`deploy/charts/ehos/templates/_openbao_config.tpl`), and
  the collector routes EHOS's namespace to tenant 2 of the same store.
- The audit record: `lib/ehos/audit.ex` writes `audit_events` and logs nothing. `ehos_app` may
  insert and select there, and triggers refuse an update, a delete or a truncate. `ehos_app` may
  change every other table, `role_bindings` among them
  (`priv/repo/migrations/20260925170000_grant_the_runtime_role.exs`).
- The migrate init container and the server share one `/tmp`
  (`deploy/charts/ehos/templates/governance.yaml`), where `ERL_CRASH_DUMP` points
  (`rel/env.sh.eex`).
- k3s has no audit policy: `deploy/tofu/cloud-init/k3s.yaml.tftpl` and `deploy/k3d/ehos.yaml`.
- Each installation administrator already reaches the cluster with a certificate of their own
  (D-199, built in `ehosctl`). Only the API server's audit log is missing to name them.
- The tests: `deploy/charts/ehos/tests/telemetry_test.yaml` and `openbao_test.yaml`;
  `test/cluster/telemetry_test.exs`, `telemetry_failover_test.exs` and `telemetry_soak_test.exs`;
  `test/ehos/audit_test.exs`.
- The architecture: `docs/architecture/operation/logs-and-telemetry.md` and
  `docs/architecture/evidence/what-is-recorded.md`, each with a "falls short" section.

## Out of scope

- Backups of an installation's databases and EHOS's database on Cloud SQL (decision 1).
- The outbox, the signed seals, forged rows and migrations as the owner (decision 2).
- Traces in the installation, and an application's logs past 7 days: they stay telemetry (D-93).
- A retention for the receiver: the company sets it, and the guide says so (D-225).
- A bound on the disk of all environments together (#624).

## Phase 1: stop the silent loss of lines

The store and the collector stop losing lines without a trace, and no credential on the server can
hide lines.

Done when: the chart tests and CI's Cluster job show each item below. Stop after: yes.

- **1.1 · The log store's credentials split (#560).** vmauth in front of VictoriaLogs, pinned by
  digest: the collector's credential may only insert, the governance plane's may only select. The
  partition, merge and flush paths get random keys that no pod mounts. The store's network rule
  admits only vmauth. A record amends D-94, which kept one credential while there is one node.
  - Tests first: `deploy/charts/ehos/tests/telemetry_test.yaml` (modified) for vmauth's
    configuration, the keys and the network rule; a Cluster test that the governance plane's
    credential is refused on `/insert` and `/internal/partition/detach`, and the collector's on
    `/select`.
- **1.2 · EHOS's own lines on a store of their own (#2443).** EHOS's tenant and OpenBao's audit
  get a VictoriaLogs instance with a volume of its own, so the applications' lines cannot fill it.
  The governance plane reads EHOS's own logs from it.
  - Tests first: the chart test for the second store and its route; a Cluster test that floods from
    one workload and finds EHOS's lines from before the flood.
- **1.3 · The collector's queue on the node's disk (#450).** The exporters' `sending_queue` uses
  `file_storage`, with a bound in bytes that fits the node, retry with no time limit, and no
  `batch` processor if it hides export failures from `file_log`. A dropped line is counted, in the
  collector's metrics and in a line EHOS's own logs show. A record amends D-96.
  - Tests first: the chart test for the queue; `test/cluster/telemetry_failover_test.exs`
    (modified): the store down for 10 minutes and a restart of the collector lose no line.
- **1.4 · A limit per workload in the collector (#458).** Collector 0.162.0 has no limit per
  source, and its contrib image has no `memory_limiter` extension. So each node runs a second
  collector for EHOS's own files alone, with its own memory, CPU and queues, the destination's
  among them (D-246). The applications' collector reads only the environments' files,
  and its OTLP receiver takes gzip as its only compression. A record says what the applications
  still share.
  - Tests first: the chart test for both collectors, their paths, queues and network rules, and
    the compression; a Cluster test that floods over OTLP and files from one pod while EHOS's
    lines still arrive within a minute, EHOS's collector does not restart, and another
    application's line still arrives.
- **1.5 · A `/tmp` of its own for `migrate` (#2445).** An emptyDir of its own for the init
  container, and `ERL_CRASH_DUMP_BYTES=0` in `bin/migrate`, which runs as the owner: the pod's
  environment sets no `ERL_*` variable (D-224).
  - Tests first: `deploy/charts/ehos/tests/governance_test.yaml` (modified).
- [ ] `mix test` for the files each step changes
- [ ] `MIX_TEST_PARTITION=<name> mix precommit`
- [ ] CI's Cluster job green on each pull request that touches `deploy/`

## Phase 2: collect what is missing

The traces an investigation needs are collected: requests from the internet, the server's own
logs, the API server's actions, and changes of rights made outside EHOS.

Done when: each source below shows in EHOS's logs on CI's cluster, and step 2.4's check finds a
role binding written in the database with no audit row. Stop after: yes.

- **2.1 · The ingress controller's access log and the security tenant (#2313).** Traefik writes
  its access log in JSON, with the client's address and the time, and drops the query string
  itself. Traefik's values are ehos-tools' installer's, so this needs an `ehos_platform` commit that
  eh-os pins. The collector keeps the lines of `kube-system`, the ingress controller's namespace,
  `cnpg-system` and `cert-manager` in a security tenant of their own. A stranger decides how much
  the access log writes, so the tenant gets a store and a limit of its own, not EHOS's (D-233); a
  record decides its shape. EHOS reads it as it reads its own logs, through the console, the API
  and `ehosctl`.
  - Tests first: the chart test for the store, vmauth's routes and the collector's route; unit
    tests for the reading; a Cluster test that a request to an application shows its client
    address in the security tenant, and that its query string does not.
- **2.2 · The server's own lines: SSH, sudo and k3s (#2313).** The server's rsyslog writes them to
  `/var/log/ehos/node.log`, and EHOS's own collector reads the file into the security tenant
  (D-245). Cloud-init writes the three files of a new server, and `docs/INSTALLING.md` has the steps
  for one that runs. The arguments of a sudo command are dropped before a line leaves (D-225).
  - Tests first: `tofu_test.exs` for the files and the guide; `server_logs_test.exs`, a container of
    Ubuntu with systemd, from a real SSH login to the pinned collector; the chart test for the
    receiver, its mount and its route; a Cluster test that follows a line from the node's file to
    the security tenant.
- **2.3 · The API server's audit log (#561).** An audit policy in
  `deploy/tofu/cloud-init/k3s.yaml.tftpl` and `deploy/k3d/ehos.yaml` that records at least the
  writes to EHOS's kinds, Secrets, RoleBindings and namespaces, and each request's user. The
  collector reads the log from the node. An existing installation gets it with its next `ehosctl`
  upgrade, which ehos-tools' issue for this step says. The same upgrade writes the three files of
  D-245, checks that rsyslog runs, and makes the directory.
  - Tests first: a Cluster test that a `kubectl` write names the user of its certificate.
- **2.4 · A change of rights outside EHOS leaves a trace (#2442).** A record first chooses between
  triggers that fill a `state_changes` table and writes through functions only. A scheduled check
  then finds a change with no audit row and says so in EHOS's own logs.
  - Tests first: in `test/ehos/` (new file), a role binding written by raw SQL is found, and one
    written through EHOS is not.
- [ ] the focused tests of each step
- [ ] `MIX_TEST_PARTITION=<name> mix precommit`
- [ ] CI's Cluster job green

## Phase 3: send the evidence off the server

The evidence leaves the server as it is written, to a receiver the company holds, and a gap, a
change or a stop in the audit record shows there.

Done when: CI's Cluster job shows that the receiver gets the platform tenant, the security tenant
and the audit lines, and no application line or trace, and that the chain and the heartbeat hold.
Stop after: yes.

- **3.1 · Google Cloud accepts the collector's OTLP (#2444).** A trial in a temporary project:
  the collector's `googleclientauth` extension, or what Google's OTLP intake accepts, with a
  service account that may only write logs. The result goes on the issue. If the collector cannot
  send there alone, the step stops and the user chooses between a relay and another receiver.
  No pull request: a trial against Google.
- **3.2 · The audit record as chained log lines (new issue).** After a row of `audit_events`
  commits, the server writes one line through a handler of its own, with no level filter. One
  process per server instance numbers and chains the lines outside the transaction. It carries the
  row's canonical JSON as one string, writes a heartbeat every minute, and counts the lines its full
  queue dropped (D-225). The database itself writes some rows, `rights.change_outside` (D-266), with
  no call to the server's code, so the server must find them and send them too.
  - Tests first: `test/ehos/audit_test.exs` (modified): a committed row writes one line with the
    next number and the hash of the line before; a rolled-back row writes none; a decision does not
    wait when the queue is full; the heartbeat carries the head of the chain.
- **3.3 · The endpoint for evidence in the chart (#2444).** A second endpoint, apart from
  `telemetry.destination`, which gets the platform tenant, the security tenant and the audit lines.
  The chart refuses one in the cluster or over http. An access line loses its path tokens and query
  string before it leaves. The audit line passes unchanged, and only lines from the governance
  plane's pods keep the audit mark. The endpoint takes a static header, or Google's credential as
  step 3.1 found.
  - Tests first: the chart test for the routes, the refusals and the redaction; a Cluster test
    with the receiver of decision 5.
- **3.4 · The console, `ehosctl` and the guide (new issue).** The console says when no receiver for
  evidence is set. `ehosctl` gives the audit rows with their hashes, for a comparison with the
  copy, in its own issue in ehos-tools, with its row in `docs/ehosctl.md`. `docs/INSTALLING.md`
  gets the receiver's duties and the steps for Google Cloud Logging, the retention lock among them.
  - Tests first: a LiveView test for the console's notice; the router test for `docs/ehosctl.md`.
- [ ] the focused tests of each step
- [ ] `MIX_TEST_PARTITION=<name> mix precommit`
- [ ] CI's Cluster job green

## Phase 4: the closing test, the run on Kestrow and the architecture

The judge runs and shows what is expected.

Done when: the Cluster test of #2450 passes in CI, and the run on Kestrow shows each item of
"Expected", recorded in `docs/evidence/` (new file). Stop after: yes.

- `test/cluster/` (new file): the closing test, with the receiver of decision 5.
- The run on Kestrow: a temporary GCP project, a log bucket with the shortest retention and no
  lock, a service account that may only write. Then: a request whose address is found, an action
  through EHOS and one through `kubectl` named, an audit line held back and a heartbeat stopped,
  each found in the copy, and an SSH login and a sudo command on the server. Then the record is
  written and the project deleted.
- `docs/architecture/operation/logs-and-telemetry.md` and
  `docs/architecture/evidence/what-is-recorded.md`: their "falls short" sections, badges and
  diagrams, with the `ehos-dev:architecture` skill.
- [ ] the closing test in CI's Cluster job
- [ ] `mix ehos.docs.check` and `mix ehos.gen.diagrams --check`
- [ ] the run on Kestrow, recorded, and the temporary project deleted

## Docs

- `docs/INSTALLING.md`: the receiver for evidence, its duties and the Google Cloud steps (step 3.4).
- `deploy/charts/ehos/README.md` and `values.yaml`: the new values (steps 1.1 to 1.4 and 3.3).
- The architecture pages above, `docs/architecture/maturity.yml` and the glossary for "evidence"
  and "receiver for evidence", if it does not hold them (phase 4).
- D-225's "Confirmation" items, checked off as their steps merge.
- `docs/ROADMAP.md`: this plan's line, and its close when phase 4 merges.
