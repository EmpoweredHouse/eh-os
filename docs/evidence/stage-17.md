# Evidence · Stage 17 · Events between applications

The record that closes Stage 17, per [TESTING.md](../TESTING.md#evidence). Every result cites a
build, a run, an issue or a pull request; a result shown by hand says who showed it, when and where
it is recorded.

**Status: closed** on the merge of this record. The stage's code is released in EHOS 0.33.0 to
0.36.0: 0.33.0, tag `v0.33.0` on `5a649f12`, carries steps 1 to 8; 0.34.0, tag `v0.34.0` on
`d7bda455`, steps 9 to 12, the bus proxy and the closing test; 0.35.0, tag `v0.35.0` on `8d499ba4`,
carries them unchanged; and 0.36.0, tag `v0.36.0` on `98bea5a1`, turns events on by default
(PR #2077). The bus proxy's memory request of 256 MiB, measured in step 13, is PR #2106, merged as
`859042b79` on 4 December 2026, and is carried by the next release. The application's half is
released in ehos_contract v0.19.0 (`ehos_contract_auth` 0.20.0), and the template's in `ehos_bus`
0.1.0, `ehos_app` 0.41.0 and 0.42.0, and `ehosctl` 0.56.0 to 0.59.0. Each step's record of decisions
and proof is its issue under the
[Stage 17 milestone](https://github.com/EmpoweredHouse/eh-os/milestone/30), from step 1's (#1907) to
step 13's (#2072), and EmpoweredHouse/ehos_contract#702 for step 2. The plan is
[stage-17-events-between-applications.md](../plans/stage-17-events-between-applications.md). The
stage builds [D-41](../adr/0041-integration-events-publish-consumes-and-inbox.md) and
[D-206](../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md),
and decides
[D-210](../adr/0210-an-application-s-adapter-talks-to-its-bus-proxy-in-json-over-http-under-v1-with-a-batch-to-publish-a-long-poll-per-durable-consumer-and-an-opaque-acknowledgement.md),
the bus proxy's HTTP interface, accepted by the user on 29 November 2026 (#1959).

## Build identity

| Item | Value |
| --- | --- |
| EHOS | Tag `v0.36.0` on `98bea5a1`, the merge of the release pull request #2079. The release workflow's full Cluster run on that commit, [run 47218242167](https://github.com/EmpoweredHouse/eh-os/actions/runs/47218242167), attempt 2, passed every job, `Events applications` and `Cluster (failover)`, which runs the closing test, included; its first attempt failed in `Cluster (load)` alone, on the data-session bound of #1624, and the workflow tagged the commit once that job passed again (#2087). The nightly full run on `main` at `da3ff78bb`, after 0.36.0 and with #2081, which deploys the closing test's applications with their assistant documents, passed every job ([run 47251535369](https://github.com/EmpoweredHouse/eh-os/actions/runs/47251535369), 4 December 2026). The closing test first passed in the Cluster jobs of PR #2018's last commit, `d8f5e0df` ([run 46648332406](https://github.com/EmpoweredHouse/eh-os/actions/runs/46648332406), every Cluster job and `Events applications` passed; its Check job failed), merged as `5d381c40` on 1 December 2026, and before 0.34.0 was tagged ([run 46858487838](https://github.com/EmpoweredHouse/eh-os/actions/runs/46858487838) on `d7bda455`) |
| EHOS releases | 0.33.0, `v0.33.0` on `5a649f12`, 29 November 2026: reads `ehos.manifest/v10`, the review, the cluster object, the reader check, the landscape, NATS, accounts, streams and consumers, with events off by default; 0.34.0, `v0.34.0` on `d7bda455`, 2 December 2026: the `bus-proxy` role, a proxy per application and environment, the 128 KiB control line, the closing test; 0.35.0, `v0.35.0` on `8d499ba4`, 3 December 2026, unchanged for the stage; 0.36.0, `v0.36.0` on `98bea5a1`, 4 December 2026: `events.enabled` on by default, a stream of 64 MiB and 8 streams for a production environment (PR #2077, D-206's dated note of 3 December 2026) |
| `ehos_contract` | v0.19.0 (EmpoweredHouse/ehos_contract#705), 28 November 2026: `ehos_contract_auth` 0.20.0 writes `offers.publishes` and `needs.subscribes` in `ehos.manifest/v10` (EmpoweredHouse/ehos_contract#704). The name of a published event, `<domain>.<publication>.v<version>`, came first (EmpoweredHouse/ehos_contract#697, PR EmpoweredHouse/ehos_contract#701). Kestrow's applications run 0.21.0 |
| ehos-tools | `ehos_bus` 0.1.0, the application's adapter to its proxy (EmpoweredHouse/ehos-tools#1271); `ehos_app` 0.41.0 configures it from `EHOS_BUS_URL` (EmpoweredHouse/ehos-tools#1279); `ehos_app` 0.42.0 moves the template to ehos_contract 0.19.0 (EmpoweredHouse/ehos-tools#1320, EmpoweredHouse/ehos-tools#1322); `ehosctl` 0.56.0 shows the events on `landscape` (EmpoweredHouse/ehos-tools#1243); 0.57.0 (EmpoweredHouse/ehos-tools#1286) and 0.59.0 (EmpoweredHouse/ehos-tools#1340) make new applications from those templates. The closing test pins `ehosctl` 0.63.0, which makes applications from `ehos_app` 0.44.0 (`af081d6b2`, #2041) |
| The applications on the cluster | `events-a`, `events-b` and `events-c`, made in CI's `Events applications` job by the pinned `ehosctl init`, inside Docker builds (`mix ehos.events.apps`, #2016), each `ehos.manifest/v10`. `events-a` publishes `events-a.entry_recorded.v1`, idempotent on `entry_id`; `events-b` subscribes and is granted in production; `events-c`'s code subscribes, and its version in force asks for nothing |
| The user's installation | <https://ehos.kestrow.empowered.house/>, the Kestrow demo installation, an invented company: EHOS upgraded from 0.33.0 to 0.36.0 with `ehosctl upgrade` by the user on 4 December 2026, with `ehosctl` 0.63.0, which also ran `landscape`, `deploy`, `promote` and `call`; EHOS's image `ghcr.io/empoweredhouse/ehos@sha256:47c2229bd155a87be28f7f76293214a18520ddeb980f3b76a512ed31bbf96077`, which also runs the bus proxies. `kestrow-field-service` (EmpoweredHouse/ehos_kestrow_field_service#11; build of `main` at `d5e59b7`, image `sha256:0833caf06bbf8c8d55059de0f94be9055494f69599a2906125459fd38c27c0ce`) and `kestrow-sales` (EmpoweredHouse/ehos_kestrow_sales#14; build of `main` at `89175c9`, image `sha256:89b55b33216e58bdca49e4dafc2af3515af5f4b8efb92f010b2d8eac5c3e7de3`), both on `ehos_app` 0.44.0 and `ehos_contract` 0.21.0, manifest `ehos.manifest/v10` |

## Required to close the stage

From [TESTING.md, "What closes each stage"](../TESTING.md#what-closes-each-stage), the row
"Second application": the stage is the roadmap's "A second application", and TESTING.md has no row
numbered 17. The cluster tests ran in the Cluster jobs of the runs above; the rest run in Check on
every pull request. Each Cluster test named here is in `test/cluster/`.

| Check | Result | Build | Notes |
| --- | --- | --- | --- |
| FM-01 to FM-09 in full | in part: FM-08 passes across applications; FM-03, FM-04 and FM-06 in part; FM-01, FM-02, FM-05, FM-07 and FM-09 not shown by this stage | `98bea5a1`, run 47218242167; `5d381c40`, run 46648332406 | Below, under "FM-01 to FM-09" |
| The second Delivery implementation | pass | `ec24f246`, PR #2000's last commit, run 46412287852, merged as `f3a426a6`; every full run since | `EhosBus`, the application's adapter over HTTP to its bus proxy, beside `EhosContract.Bus.Local`. `bus_suite_test.exs` runs `EhosContract.Bus.Suite` through `EhosBus`, two proxies the operator runs and the chart's NATS: 12 tests passed in `Cluster (core 2 of 2)` of run 46412287852 (#1995). ehos-tools' CI runs the suite against its own test proxy (EmpoweredHouse/ehos-tools#1271) |
| C-1 to C-4 in A.3 | in part: C-2 and C-4 for events; C-1 unchanged by the stage; C-3 not built | Check | Below, under "C-1 to C-4" |
| [PE-03](../REQUIREMENTS.md#pe-03): one process across two applications with no information moved by hand | pass, in part | EHOS `v0.36.0` on `98bea5a1`, with `kestrow-sales` at `89175c9` and `kestrow-field-service` at `d5e59b7`, on the Kestrow installation (#2072) | By hand: the user recorded the acceptance of KQ-0142, KQ-0140 and KQ-0138 in sales' pages, at 09:11:36, 09:12:19 and 09:12:54 UTC, and the assistant recorded KQ-0136 with `ehosctl call` at 09:14:19 UTC. Field service took each as an order, KO-0097 to KO-0100, with no step by a person between the two applications; KO-0097 was received at 09:11:36.448 UTC, 176 ms after its acceptance at 09:11:36.272. Each domain owner verifying that their rules held is not recorded: Kestrow is invented, and its domain owners are the user (Deviations) |
| [PE-06](../REQUIREMENTS.md#pe-06): the process with requests or events repeated, no duplicate result | pass, in part | `98bea5a1`, run 47218242167; the same builds on the Kestrow installation (#2072) | In CI, `events_closing_test.exs` repeats events twice: an entry published again under a new id, and the whole log published again after NATS's volume is emptied; `events-b` keeps one result of each (FM-04, FM-08). On Kestrow, each of the four quotes became one order, and KO-0097's `order_history` holds one `received` fact. The assistant then sent KQ-0136's acceptance again with `ehosctl call` and the same idempotency key, at 14:08 UTC: sales answered `duplicate: true` with the same command and positions, KO-0100's history still holds one `received` fact, and `order_numbering`'s last reference is still KO-0100. A business operator repeating a request through the pages is not shown |
| Bet 5: extensions to the contract language needed to express the second application | measured in part | EmpoweredHouse/ehos_contract#697 | `publish` and `subscribe` were in `ehos_contract` before the stage (the plan's "Context"). One change to the language came with it: a published event's name is built from the domain, the publication and its version, and a subscription names `{application, publication, version}` (EmpoweredHouse/ehos_contract#697, PR EmpoweredHouse/ehos_contract#701). `ehos_contract_auth` writing the manifest's two keys (EmpoweredHouse/ehos_contract#702) is not a change to the language. Kestrow's two applications (EmpoweredHouse/ehos_kestrow_sales#14, EmpoweredHouse/ehos_kestrow_field_service#11) needed none for events: `ehos_contract` 0.20.0 and 0.21.0, which they moved to, add descriptions and the assistant document, and change neither `publish` nor `subscribe` |

### FM-01 to FM-09

What runs across applications runs in `events_closing_test.exs`, in the failover tier of the full
Cluster run ([D-183](../adr/0183-the-cluster-tests-run-in-two-tiers-a-core-a-pull-request-waits-for-in-shards-and-a-full-run-nightly-and-before-a-release-which-is-tagged-only-on-a-commit-it-passed.md)).
What runs in one application is ehos_contract's, in `packages/ehos_contract/test/runtime/` there,
named as on its `main` on 4 December 2026; this stage changed none of it.

| ID | Result | Tests |
| --- | --- | --- |
| FM-01 | not shown by this stage | No test stops a process before the producing commit |
| FM-02 | not shown by this stage | No test stops a process between the commit and the relay. After NATS's volume is emptied, a reset relay publishes its whole log again (FM-04's test), which shows a log that outlives the bus, not a crash before the relay |
| FM-03 | in part, in one application | ehos_contract's `inbox_test.exs`, "a policy that raises rolls the row back, and the message is delivered again". A crash of the process, not an exception, is not shown |
| FM-04 | in part | `events_closing_test.exs`, "after NATS's volume is emptied, a reset relay publishes again and events-b notes each entry once"; ehos_contract's `inbox_test.exs`, "a message delivered twice is taken once, and both deliveries are acknowledged". Across applications the test shows a publisher's redelivery; a consumer that stops between its commit and its acknowledgement is shown only within one application, by `inbox_test.exs` |
| FM-05 | not shown by this stage | No test of a business rejection across applications |
| FM-06 | in part | A dropped subscription removes its durable consumer at the operator's next pass: `nats_streams_test.exs`, "an environment's streams and consumers follow what is in force, and come back after the server loses them". What a queued message does when the grant goes is not tested; [event-bus](../architecture/system/event-bus.md) names how long a dropped grant still delivers |
| FM-07 | not shown by this stage | JetStream drops a repeated `Nats-Msg-Id`; no test sends one id with another payload and expects a conflict |
| FM-08 | pass | `events_closing_test.exs`, "events-b's inbox takes each entry once, an entry under a new id too, and events-c's takes nothing", with `idempotent_on: [:entry_id]`; ehos_contract's `inbox_test.exs`, "the same fact under a new message id is taken once" |
| FM-09 | not shown by this stage | ehos_contract's `inbox_test.exs`, "a message that does not fit what the contract consumes is delivered again", delivers it again; nothing quarantines it with a reason |

### C-1 to C-4

The rows of [dependencies and collisions](../architecture/system/dependencies-and-collisions.md).
A.3 asks for one pair of contracts per class, each of which must block a deployment.

| Class | Result | Tests |
| --- | --- | --- |
| C-1, a name claimed twice | unchanged by the stage | A published name must begin with its application's name and a dot, so two applications cannot publish one name: `test/ehos/applications/manifest_v10_test.exs` |
| C-2, a declaration under another's name | pass, for events | A manifest that publishes under another application's name, `my` under `my-shop.…` included, or subscribes to its own names or to `ehos.`, is refused: `test/ehos/applications/manifest_v10_test.exs` (#1907, PR #1913); the CRD refuses the same, whoever writes the object: `deployment_definition_test.exs` (#1918, PR #1922); `mix ehos_contract.manifest` refuses it when the application compiles (EmpoweredHouse/ehos_contract#702) |
| C-3, a field a reader uses removed | not built | Out of the stage (the plan's "Not in this stage"): it needs D-16's build stage. A field removed from an approved publication is an authority change a person approves, not a refusal |
| C-4, a reader left on a version no longer published | pass | A promotion that stops publishing a name a version in force subscribes to is refused, also when the reader's deployments carry no graph documents: `test/ehos/promotions_readers_test.exs` and `test/ehos/promotions/reader_check_compare_test.exs` (#1924, PR #1927) |

### D-41's and D-206's *Confirmation*

| Item | Result | Tests |
| --- | --- | --- |
| `EhosContract.Bus.Suite` against EHOS's adapter, through a proxy, against NATS (D-41, D-206) | pass | `bus_suite_test.exs`, run 46412287852 (#1995) |
| FM-22: an ephemeral workload publishes nothing to production's account and consumes nothing from it | pass | `events_closing_test.exs`, "an entry events-a's candidate records in its ephemeral environment reaches nothing in production" |
| The proxy refuses a name not approved, another application's name, a field not approved, a message over 256 KiB, a fetch not granted; an application without the subscription is delivered nothing | pass, one item not shown | `bus_proxy_test.exs`, "a proxy publishes only what is approved, and hands out only its application's consumers"; `test/ehos/bus_proxy/` (#1959, PR #1964); `events_closing_test.exs`, "a field events-a's version does not approve is refused, with the whole batch" and the FM-08 test, where `events-c` takes nothing. A subscriber granted `v1` and delivered nothing under `v2` has no test of its own |
| During a rollout that removes a field, an old pod's message with it is still published | pass | `test/ehos/operator/bus_proxy_test.exs` and the "a bus proxy" block of `test/ehos/operator/deployment_controller_test.exs`, the rollout union (#1969, PR #1975) |
| The network rule: no other application's pod, other namespace or `ehos-egress` reaches A's proxy; a workload reaches no NATS | pass | `bus_proxies_test.exs`, "a workload reaches its own proxy, and neither another application's nor NATS" and "a pod in another namespace, in ehos-egress, or in another proxy's place reaches no proxy"; `nats_test.exs`, "an application's pod in an environment cannot reach it, by its name or its address" |
| The NATS user: A's reaches none of B's subjects, consumers or deliveries, and makes or lists no stream or consumer | pass | `bus_proxies_test.exs`, "one application's NATS user reaches none of another's, and no stream or consumer of its own"; `test/ehos/operator/nats/users_test.exs` |
| Two engine consumers of one name: one stopped, the other goes on, and the stopped one catches up | pass | `EhosContract.Bus.Suite`'s "every consumer of a name gets the message" and "what is published while a consumer is down arrives when it is back", through `bus_suite_test.exs` |
| Limits: a full stream still takes its publisher's messages; an ephemeral environment that fills its storage leaves production publishing | pass, the second in part | `events_closing_test.exs`, "a full stream still takes events-a's entries, and events-b receives them". Each account's storage is reserved in full within the server's store (`test/ehos/operator/nats/accounts_test.exs`, #1949), so one cannot take another's room; no cluster test fills an ephemeral account |
| P-7: with the governance plane and the operator stopped, A's message reaches B | pass | `events_closing_test.exs`, "with the governance plane and the operator stopped, an entry reaches events-b" |
| Loss: NATS's volume emptied, the streams and consumers made again, a reset relay publishes again, B takes each once | pass | FM-04's test above; `nats_streams_test.exs` |
| The manifest's authority form, and its refusals | pass | `test/ehos/applications/manifest_v10_test.exs`, `authority_form_test.exs` (#1907) |
| The landscape: in force or declared, fields, granted or declared readers, and a count of the hidden ones, only to a reader who may open the publisher | pass | `test/ehos/deployments/landscape_drawing_test.exs` (#1929, PR #1934). The arrow carries no mark of its own: the list beside the picture says it (EmpoweredHouse/ehos_contract#708) |
| P-1 restated for applications on `ehos_contract` | not shown by this stage | A.1's P-1 row: ehos_contract's tests roll an append back on an exception |
| The server's and a proxy's resources, measured with two applications, are the chart's defaults | in part | Measured on the Kestrow installation, not on k3d (Deviations). NATS: kept. A proxy: 128 MiB raised to 256 MiB in PR #2106, merged as `859042b79` |

## The roadmap's "done when"

From [ROADMAP.md, Stage 17](../ROADMAP.md#stage-17--events-between-applications) and the plan's
"Done when".

| Part | Result | Notes |
| --- | --- | --- |
| Two applications made by `ehosctl init` in one environment exchange an event | pass | In CI, `events-a` and `events-b`, run 47218242167. On Kestrow, `kestrow-sales` and `kestrow-field-service` in production, by hand, 4 December 2026 (#2072) |
| A's publication and B's subscription approved | pass | In CI, the closing test deploys and promotes them. On Kestrow, field service and its subscription were deployed to the ephemeral environment `fs-events` and promoted to production (promotion `489c39d3`), then sales and its publication from `sales-events` (promotion `d1891702`); the user approved both promotions in the console. Production then held 1 stream and 1 durable consumer |
| B's inbox takes it once | pass | FM-08 above; on Kestrow, four quotes became four orders, KO-0097 to KO-0100, KO-0097's history holding one `received` fact |
| An application without the grant receives nothing | pass, in CI only | `events-c`, in the FM-08 test: its code subscribes, and its version in force asks for no subscription; a subscription declared and never approved is not in force either, so it is the same case |
| A's proxy refuses a field A did not have approved | pass, in CI only | `events_closing_test.exs`, "a field events-a's version does not approve is refused, with the whole batch" |
| Delivery goes on with the governance plane and the operator stopped | pass, in CI only | P-7 above |
| The landscape shows the granted arrow | pass | `ehosctl landscape --env production` on Kestrow: `kestrow-sales.order_handed_over.v1`, published by `kestrow-sales`, "Read by kestrow-field-service (granted)". The console's landscape drew the arrow, seen by the user, 4 December 2026 (#2072) |

## On the server

Shown on the Kestrow installation on 4 December 2026, and recorded on #2072 and #2074.

- **The upgrade.** `ehosctl upgrade` from EHOS 0.33.0, with events off, to 0.36.0, which turns them
  on by default, passed on its first run: the first upgrade from events off to on. The NATS
  StatefulSet came up 1/1 with its claim of 10 Gi, and `ehos-bus` was made. The operator's
  connection was refused for about 12 seconds while the server waited for its configuration; then
  production's account was made, `EventsAccount: True`, with 536870912 bytes (8 streams of 64 MiB).
  No CI test takes this path (#2074).
- **The hand-over.** Sales publishes `kestrow-sales.order_handed_over.v1` when a quote is accepted,
  idempotent on `order_id`, and field service's inbox
  `kestrow-field-service.orders:inbox:order_handed_over` issues `accept_order`. The installation
  estimate and an order's progress stay calls as the person; sales needs nothing back (the user's
  decisions of 3 December 2026 on #2072). The demo's script is sales' `docs/demo.md`.
- **Measured** with `kubectl top`, at rest after the four hand-overs, on a node of 2 CPUs and 8 GiB
  with 75% of its memory used: the NATS server 4m CPU and 11 MiB, under its requests of 50m and
  64Mi, which stay; each of 4 bus proxies 1m CPU and 237 to 240 MiB, over its request of 128Mi,
  raised to 256Mi in PR #2106. Why a proxy uses that much is #2104; the measurement is on #1972.

## Found by the stage and fixed in it

- **A certificate of the data CA for NATS** was refused on upgrade by a release's admission policy,
  and would have let a database's certificate pass as a NATS peer: NATS has a CA of its own, and
  D-206 a dated note of 28 November 2026 (#1931, PR #1948).
- **The NATS cluster test ran out of memory** in the operator's container (#1931, PR #1952; #1949).
- **Every operator replica wrote NATS's configuration**, not only the leader (#1937, PR #1951).
- **A promotion's reader check decoded every manifest in force**: each version's events are read
  once on a node (#1926, PR #1934).
- **An installation running events could not be upgraded**: the NATS claim template carried the
  chart's version (#1976, PR #1975).
- **A bus proxy with many events never connected**: NATS's control line of 4 KiB was shorter than
  its credential, and the chart sets 128 KiB (#1995, PR #2000).
- **A bus proxy's user could outgrow what NATS takes** in CONNECT during a rollout or with many
  grants: such a version is refused with `EventsTooMany` (#2001, PR #2008).
- **A proxy refused with `EventsTooMany` stopped renewing its user** (#2009, PR #2012).
- **A refused rollout union read the workload twice** in one pass (#2013, PR #2014).
- **The template's applications got no bus proxy** until the template moved to ehos_contract 0.19.0
  (#1997; EmpoweredHouse/ehos-tools#1320, EmpoweredHouse/ehos-tools#1327).
- **The closing test's subscribers implemented no module** for their contract's policy and
  aggregate, so their inbox raised on every message: found by the test's first full runs (#2016).
- **The event bus page claimed events carry no personal field**, which only the publisher's
  compiler checks (#2022, PR #2044).
- **A stream reserved 1 GiB**, so staging, production and one preview filled the server's store: a
  stream holds 64 MiB and a production account 8 streams (the user's decision of 3 December 2026,
  #2072, PR #2077).
- **Tests that failed now and then**: the endpoint's 413 test (#2023, PR #2045), an environment's
  status read before the operator wrote its generation (#2025, PR #2046), the image build on
  lazy_html's download (#2028, PR #2042), a new environment's pod reaching another namespace once
  (#2057, PR #2065), the NATS streams test on a slow key read (#2058, PR #2064), the NATS accounts
  test on a timed-out connection (#2088, PR #2093).
- **The release of 0.36.0 was not tagged** at first: `Cluster (load)` failed by chance and passed
  again (#2087).
- **#1917**, the tag `v0.32.0` pushed with no release, was settled by the releases that followed.

## Carried

Open under the milestone when this record was written; they move to the *Hardening* milestone.

- #1912, a test runs the 29 September digest migration again, as it runs the 6 October one;
- #1921, an EhosDeployment's events have no bound on their total size, and their consumers no
  quota;
- #1938, a crash in the call that writes NATS's keys can print them in the operator's log;
- #1946, the NATS CA's policy holds the server's certificate by its name, not by what it certifies;
- #1947, the operator keeps the NATS CA it read at start;
- #1950, NATS accounts of environments removed outside the operator's teardown stay on the server;
- #1955, each environment's pass reconnects to NATS and rereads its keys every 30 seconds;
- #1956, a durable consumer made more than 5 minutes after its grant misses what was published in
  between;
- #1961, a failed NATS cluster test can print an account's key in CI's log;
- #1962, a NATS reply that comes just after the proxy stopped waiting stays in its connection's
  process;
- #1972, bus and egress proxies use memory that no environment's quota counts;
- #1973, a new version's first pods can publish a new event before its bus proxy takes it;
- #1977, the network picture leaves out the server for events and the bus proxies;
- #1979, a bus proxy that mounts its previous configuration loses NATS once that user is revoked;
- #1986, `ehosctl upgrade` from 0.33.0 fails where events are on, until the NATS StatefulSet is
  deleted by hand;
- #2021, pages may still say no correlation crosses between applications;
- #2024, a full Cluster run of a commit from before the closing test fails in `Events
  applications`;
- #2043, the image build stops when esbuild's download fails;
- #2074, no CI test upgrades an installation without events to a release that turns them on;
- #2075, an installation that ran events with 1 GiB streams may never shrink them to 64 MiB;
- #2076, `ehosctl` cannot set the chart's events values;
- #2098, the NATS server logs a TLS handshake error at every probe of the kubelet;
- #2103, the review of a promotion that starts a publication says it changes nothing;
- #2104, a bus proxy uses 240 MiB at rest, as much as the governance plane;
- #2105, a subscriber whose publisher is not in its environment logs a warning every 30 seconds;
- #2107, nobody is told when an event between applications is stuck, redelivered or missed;
- #2108, a message a subscriber never handles is retried until its stream drops it, with no trace;
- #2109, nothing checks that a process across two applications finished;
- #2128, FM-01 to FM-09 are not all shown across two applications.

In the other repositories:

- EmpoweredHouse/ehos-tools#1212, `ehosctl deploy` and `promote` do not show the events a version
  changes, and nothing in `ehosctl` lists the events in force: the console and the API do (P-4);
- EmpoweredHouse/ehos-tools#1272, EmpoweredHouse/ehos-tools#1273,
  EmpoweredHouse/ehos-tools#1276, EmpoweredHouse/ehos-tools#1277, on `ehos_bus` and the installer;
- EmpoweredHouse/ehos_contract#703, two of EHOS's event rules left to the deploy;
- EmpoweredHouse/ehos_contract#708, the landscape's canvas draws an approved and a declared arrow
  alike.

Beyond the stage, as the plan says: restricted publications, the check of fields a reader reads
(C-3), a run assembled across applications, encryption at rest of the streams and TLS from a
workload to its proxy, and a workload identity.

## Deviations

- **What a live demo cannot take is shown in CI only.** An application without the grant, a
  refused field, the governance plane and the operator stopped, a full stream and NATS's volume
  emptied are shown by the closing test on applications from the template (step 12), not on the
  Kestrow installation, as #2072's "Out of scope" and the plan's step 13 decide.
- **The resources were measured on the Kestrow installation**, not on k3d as D-206's confirmation
  says: the plan's step 13 moved the measurement to a server with two applications. NATS's requests
  stay; the proxy's request rises to 256 MiB in PR #2106, merged as `859042b79`, in the next release.
- **D-206's numbers changed under the stage**, each with a dated note: NATS's own CA, not the data
  CA (28 November 2026, #1931), and a stream of 64 MiB, not 1 GiB, with 8 streams for a production
  account (3 December 2026, #2072).
- **PE-03's and PE-06's domain owners** are the user, for an invented company: no client's domain
  owner verified their rules.
- **FM-01 to FM-09 are not shown in full**, though TESTING.md's row for the stage, "Second
  application", asks for it. FM-08 passes across applications; FM-03, FM-04 and FM-06 are shown in
  part, and FM-01, FM-02, FM-05, FM-07 and FM-09 not at all, as the rows above say. The user decided
  on 4 December 2026 to close the stage with this deviation: the stage built the transport between
  applications, and the rest belongs to the engine's inbox and relay in `ehos_contract` or to open
  follow-ups. What is left is #2128.
