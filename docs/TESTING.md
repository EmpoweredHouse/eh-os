# Testing and evidence

**Status: proposed, run for Stages 3, 4, 5, 10, 11 and 12 only.** Their checks have run against
EHOS builds, recorded in [evidence/stage-3.md](evidence/stage-3.md),
[evidence/stage-4.md](evidence/stage-4.md), [evidence/stage-5.md](evidence/stage-5.md),
[evidence/stage-10.md](evidence/stage-10.md), [evidence/stage-11.md](evidence/stage-11.md) and
[evidence/stage-12.md](evidence/stage-12.md).
Every other result reads *not run* until a stage produces evidence tied to a tested build.

This document says how we know EHOS works. It answers three questions, each with a different kind of
evidence, and says what counts as evidence, where each check runs and what closes each stage of the
[roadmap](ROADMAP.md).

It does not define the checks EHOS offers to a client's project — compile gates, generated denial
tests, composition checks, the conformance report. Those are the product, and they are specified in
[ARCHITECTURE.md](ARCHITECTURE.md) and [D-06](ADR.md#d-06). This document says how we prove that
those checks do what the architecture says they do.

## The rule

> A capability is not delivered because code exists. It is delivered when it was tried against the
> case it claims to handle, and the result is attached to the build that did it.

- **Failed, blocked and unrun stay visible.** A check that could not run did not pass. Every
  evidence record lists all three.
- **Thresholds are set before the run and never lowered to make it pass.** A wrong target is changed
  deliberately, in writing, with the reason and the name of whoever decided, and not at the moment it
  fails. This applies to agents as much as to people: a change that edits an expected value to turn a
  test green is a change to the target and is reviewed as one.

---

## Three questions

| | Question | Proven by | Runs | Automated |
| --- | --- | --- | --- | --- |
| **A** | Does EHOS keep the promises the architecture makes? | Tests that try to break each promise | Locally and in CI, on every change | Yes |
| **B** | Does the conformance report tell the truth? | Drift injected into a known application, and a realistic log | CI, plus a measured run per stage | Mostly |
| **C** | Does anyone need it? | Product evals with real users, and the bets | At a pilot | No |

A strong answer to one question is not an answer to another. A green CI says nothing about C. A
successful product eval on a platform that fails A is a demo, not evidence. And B is the question the
product exists for, which makes it the easiest to leave for last: the prototype built everything
around the report before it built the part of the report that matters most ([G-7](ADR.md#g-7)).

---

## The reference system

All three questions are asked of the same fixture, so a result in one can be compared with a result
in another.

- **Sales and Delivery** from [examples/bounded-contexts.md](examples/bounded-contexts.md), each a
  separate workload with its own contract, schema, event log and credentials.
- **A second, contract-compatible Delivery**, selected by configuration, to prove that nothing in
  the platform assumes the first one. It is a fixture, not a product.
- **Principals of every kind** from [who can act](architecture/authority/principals.md): a sales operator, a
  delivery lead, a read-only observer, a narrowly scoped integration principal, an agent with its
  owner, a deployment identity.
- **Seeded cases**: one qualified opportunity per environment, one unsupported-currency case, and the
  drift catalogue in [B.2](#b2-the-drift-catalogue).

Until a second application exists (roadmap Stage 1–2), the engine's suites run against the
prototype's own contracts, three of which come from a real engagement.

Three rules for the fixture:

- **Nothing of ours is mocked in A or B.** A real PostgreSQL, the real relay, the real engine. Every
  failure worth testing is a failure at a seam between an application and something it does not
  control, and a mock of that seam tests the mock.
- **A mock generated from a contract ([the old architecture document, §5.3](https://github.com/EmpoweredHouse/eh-os/blob/04d7e78a/docs/ARCHITECTURE.md#53-which-other-applications-are-in-an-environment))
  proves shape, not behaviour.** A test that passes only against the mock is recorded as such.
- **The fixture has no tenants.** [D-08](ADR.md#d-08) removed them; where the example speaks of
  tenant A and tenant B, the fixture uses two environments.

---

## A. Promises

### A.1 The nine properties

[ARCHITECTURE.md](ARCHITECTURE.md#the-properties-that-never-break) lists nine properties that
any component breaking is wrong however well it works, and
[what holds everywhere](architecture/cross-cutting/properties.md) says what enforces each. Each
should have a test whose job is to break it; a property, or the part of one, that no test tries to
break is a claim.

The table says, for each, which tests exist and what they break, then what no test tries yet. A test
of eh-os is named by its path in this repository, and one of ehos_contract by its path in that
repository. Many of eh-os's carry `@tag evidence: "P-n"`, not all of them; `--only` runs the
cluster's among them too, and one of those scales EHOS to zero, so
`mix test test/ehos test/ehos_web test/mix --only evidence:P-6` is the way to run the others.

Every test here assumes the governance plane is honest. One that is compromised signs a credential
with any capability for any audience, deploys to production, and migrates its own audit record as
its owner, and deploys a workload with any application's database as its schema's owner
([what it reaches](architecture/cross-cutting/governance-plane-trust.md)). What rests on it does not
hold against it: P-3 and P-6, for applications as for EHOS, EHOS's half of P-1, and the keys behind
P-7.

| # | Property | What tries to break it | What no test tries yet |
| --- | --- | --- | --- |
| P-1 | A state change and its event are written together, or neither is | In EHOS, a decision whose change fails leaves no allowed row and records the refusal, and the audit record refuses `UPDATE`, `DELETE` and `TRUNCATE` even to its owner (`test/ehos/audit_test.exs`); a change of rights that commits with no allowed row of its transaction is reported by the database (`test/ehos/audit/changes_outside_test.exs`, [D-266](adr/0266-the-database-traces-every-change-of-rights-in-a-table-the-server-cannot-write-and-reports-at-commit-each-one-with-no-audit-row-of-its-transaction.md)). In an application, an exception in a projection or in what a policy issued rolls the append back (ehos_contract's `packages/ehos_contract/test/runtime/dispatch_inline_test.exs`), and the log refuses `UPDATE`, `DELETE` and `TRUNCATE` (`packages/ehos_contract/test/store_schema_test.exs`, "append-only") | Stopping the process between the first write and the commit ([#667](https://github.com/EmpoweredHouse/eh-os/issues/667), [ehos_contract#368](https://github.com/EmpoweredHouse/ehos_contract/issues/368)). Every test fails by an exception, which the code under test rolls back itself. The audit record's triggers refuse a change only while they stand: its owner can drop them, and every start of EHOS's image migrates as that owner ([#569](https://github.com/EmpoweredHouse/eh-os/issues/569)) |
| P-2 | Nothing is declared twice | EHOS's own generated files: `--check` fails on an output edited by hand or with no source (`test/mix/tasks/ehos.gen.crds_test.exs`, `tools/ehos_dev/test/mix/tasks/ehos.gen.diagrams_test.exs`; the diagrams' generator is ehos-tools' `ehos_diagrams`, whose own tests check that eh-os's ten outputs come out unchanged, D-153). ehos_contract's pages and schema lock the same way (`packages/ehos_contract/test/pages_test.exs`, `packages/ehos_contract/test/schema_lock_test.exs`), and the manifest it builds for EHOS's ledger equals EHOS's fixture (`packages/ehos_contract_auth/test/manifest_test.exs`) | Regenerating an application's capabilities, manifest, specifications or client from a clean checkout and diffing them. EHOS cannot tell a manifest edited by hand from a generated one |
| P-3 | No application reads another's data | Across workloads, an application's runtime role can read no other application's schema, and its owner creates nothing outside its own (`test/cluster/binding_test.exs`). Inside one workload, the engine's check finds a reaction declared `:in_transaction` on another context's event (ehos_contract's `packages/ehos_contract/test/check_contracts_test.exs`), and refuses one that declares no delivery (`packages/ehos_contract/test/dsl/contract_links_siblings_test.exs`) | Refusing at compile time a module that queries a sibling context's tables; nothing does. Showing that a call to another application does not join the caller's transaction |
| P-4 | Every surface reaches the same authorization decision | In EHOS, every action of the audit record is done through the API by a route of the router, or says why not (`test/ehos_web/console_actions_test.exs`), and the same forbidden request through the API and through the function the console calls leaves the same refusal and the same row: a credential (`test/ehos_web/sign_in/terminal_test.exs`), a deployment's preview (`test/ehos_web/controllers/deployment_controller_test.exs`), the console's agreements and terminals (`test/ehos_web/controllers/agreement_controller_test.exs`, `test/ehos_web/controllers/terminals_api_test.exs`). A command of ledger's sent through `ehosctl` is refused and recorded by ledger as the same call sent to its address (`test/cluster/ehosctl_test.exs`). In an application, `assert_every_entry_refuses/3` calls each declared capability's door with a credential granting every other one, and expects a refusal and nothing written (ehos_contract's `sandbox/test/rehmed_authorization_test.exs`, `sandbox/test/identity_seam_test.exs`) | Enumerating the entry points of a running server. Comparing a refusal on the console's page itself with the API's: the tests call the function the page calls. Sending the same command through two doors of an application: the helper takes one door per capability, and its callers name HTTP routes. It says itself that it proves each door refuses, not that every path passes through one |
| P-5 | The platform never inspects application code | What EHOS accepts is held: it is sent an application manifest ([D-32](adr/0032-application-manifest.md)) and an image digest, and refuses a manifest with a field it does not know, at any level (`test/ehos/applications/manifest_v2_test.exs`) | The property itself: it holds by construction, since EHOS fetches nothing from an application's repository or image, and no test tries to make it |
| P-6 | Asking for a permission is not having it; an application's grant is for one environment | A capability the credential does not grant is refused at the call (ehos_contract's `packages/ehos_contract/test/runtime/authorizer_test.exs`), and so is a credential for another environment's audience (`packages/ehos_contract_auth/test/verify_test.exs`). In EHOS, an application's role is bound in one environment only and holds nothing in another (`test/ehos/authority_test.exs`, `test/ehos/role_bindings_test.exs`), a credential is refused where the caller's role is not bound (`test/ehos/credentials_test.exs`), production refuses an ephemeral environment's credential (`test/cluster/isolation_test.exs`), and a grant holds what was bound and nothing more (`test/cluster/first_deployment_test.exs`). A deployment that puts another authority in force is refused to a deployer who may not register it (`test/ehos/deployment_decisions_test.exs`), and a promotion that does waits for an approver who may also register it (`test/ehos/promotions_test.exs`, [D-119](adr/0119-approving-a-promotion-that-puts-another-authority-in-force-needs-the-right-to-register-it-and-it-waits-only-for-whoever-holds-both.md)). A preview made with `ehosctl`'s `--no-role-bindings` gets no role binding and no people agreement from its environment template, however often a person deploys there (`test/cluster/template_entries_test.exs`), and the same person and build without it get both (`test/cluster/template_entries_full_test.exs`, in the full run; [D-161](adr/0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md)) | None for an application's grants, while the governance plane is honest. A platform role can be bound for the whole platform or one application, so a grant of EHOS's own is not always for one environment, by design |
| P-7 | EHOS configures the path and is not on it | With the governance plane stopped, a connection to EHOS's address fails, ledger's clerk records an entry and its auditor is refused, a deleted pod of ledger's is replaced and decides as the old one did, and a change by hand to ledger's objects is undone, and the people directory's addresses, the check of what people may do among them, fail with it while ledger serves, the exception of D-81 and D-259 (`test/cluster/governance_stopped_test.exs`, in the full run, [D-183](adr/0183-the-cluster-tests-run-in-two-tiers-a-core-a-pull-request-waits-for-in-shards-and-a-full-run-nightly-and-before-a-release-which-is-tagged-only-on-a-commit-it-passed.md)). See also [A.2, outages](#outages) | A run between two applications: the test runs one. The page that says EHOS cannot be reached is shown by appunite-equipment's tests, not on a cluster, since ledger has no pages ([Stage 11's evidence](evidence/stage-11.md)). Signing in and renewing a credential also need EHOS, so calls between applications stop when their credentials expire; no test shows that exception. An application that asks EHOS who may do a task (D-259) gets no answer in that time, as for the list. It must say so and assign nobody: the example in ehos_contract shows it in its own tests, and no test here does |
| P-8 | A correlation identifier from the first command | In an application, a command dispatched with none is given one, and its lines carry it (ehos_contract's `packages/ehos_contract/test/runtime/log_metadata_test.exs`); one that is not a UUID is refused before anything runs (`packages/ehos_contract/test/runtime/plug_test.exs`, `packages/ehos_contract/test/runtime/call_test.exs`). An event published by one contract and taken by another keeps it, over the local bus (`packages/ehos_contract/test/runtime/inbox_test.exs`), and the bus proxy passes it on (`test/ehos/bus_proxy/publish_test.exs`, `test/ehos/bus_proxy/consume_test.exs`) | Writing an event without one: the log's column refuses it, and no test tries. An event's causation may be empty. No test follows it between two deployed applications. A call between applications carries none unless the caller sends it. EHOS's audit record does not hold it, and no part assembles the run ([G-14](ADR.md#g-14)) |
| P-9 | An unanswered question is never a negative answer | The engine keeps "not yet" and "could not tell" apart from "broken": a run whose window is open is pending, an empty log is no verdict, no activity is no basis for a finding (ehos_contract's `packages/ehos_contract/test/conformance/promise_edges_test.exs`, `packages/ehos_contract/test/conformance/promise_test.exs`, `packages/ehos_contract/test/conformance/report_test.exs`, `packages/ehos_contract/test/conformance/paths_test.exs`). EHOS says what it could not read is not shown, not that there is none (`test/ehos_web/live/installation_live_test.exs`) | The comparison as a whole: the drift catalogue, [B.2](#b2-the-drift-catalogue), has no case in either repository |

### A.2 Failure modes

Each row is a test that must exist before the stage that needs it can close. IDs are stable so that
an evidence record can cite them.

#### Between applications

From [examples/bounded-contexts.md](examples/bounded-contexts.md#failure-behavior), where the table is
the specification rather than an illustration.

| ID | Failure | Asserted behaviour |
| --- | --- | --- |
| FM-01 | Crash before the producing commit | No state change, no event, retry permitted |
| FM-02 | Crash after commit, before relay | The queued event survives restart and is delivered |
| FM-03 | Crash during the consuming transaction | No partial state, no orphan receipt |
| FM-04 | Crash after commit, before acknowledgement | Redelivery returns the prior outcome; exactly one result remains |
| FM-05 | Business rejection (unsupported currency) | Durable rejection, no infinite retry, a person can investigate |
| FM-06 | Permission revoked while queued | Execution refused or held; no domain effect |
| FM-07 | Same event identifier, different payload | Conflict raised; altered content never silently accepted |
| FM-08 | New event identifier for an already accepted event | The declared business key prevents a second result |
| FM-09 | Unsupported schema version | Quarantined with a reason; never discarded, never guessed |
| FM-10 | Telemetry collector unavailable | Domain work completes; the event log and outbox are intact |

#### Outages

From [when something breaks](architecture/evidence/when-something-breaks.md). Every row has the same shape: what was already
agreed and recorded keeps standing, only what needs a decision stops.

| ID | Failure | Asserted behaviour |
| --- | --- | --- |
| FM-11 | Governance plane down | Applications serve; credentials verified locally; nothing new deployed, granted or created |
| FM-12 | Governance plane returns | Desired and actual state reconcile. Designed for deployments by [D-65](adr/0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md): the operator keeps what EHOS's objects say, and the governance plane brings each deployment's record up to date when it returns. Still open: an object no current row names, which D-65 leaves deferred ([#68](https://github.com/EmpoweredHouse/eh-os/issues/68)), and a workload's grants in other applications' contracts ([G-20](ADR.md#g-20)). No test yet; recorded as blocked, not skipped |
| FM-13 | The bus adapter is down | Producers commit normally; events wait; consumers catch up with none lost or duplicated |
| FM-14 | A declared external system is down | The run is suspended, not reported as a breach ([DR-08](#b2-the-drift-catalogue)) |
| FM-15 | One consumer down | Other consumers continue; its work waits and is delivered when it returns |

#### Authority

From [reachability](architecture/application/reachability.md) and [authority](architecture/authority.md).

| ID | Attempt | Asserted behaviour |
| --- | --- | --- |
| FM-16 | A credential asked for an application × environment where no role bound to the caller grants a capability, or on behalf of an agent the caller does not own ([D-31](adr/0031-roles-and-the-union-credential.md)) | Refused at issuance and recorded, like a missing capability |
| FM-17 | A deployment credential used as a runtime credential, and the reverse | Refused |
| FM-18 | An agent granted more than its owner holds, or a grant through an application beyond the granting person's rule | The agent's grant is refused when created, and holds nothing beyond what its owner holds when used ([D-47](adr/0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)). A grant through an application is refused and recorded for a role the rule does not name, a platform role, another application's role, another environment, or any credential other than the one EHOS issued for the granting person when their application exchanged the one they signed in with ([D-112](adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)) |
| FM-19 | An expired or foreign-signed credential while the governance plane is down | Refused locally |
| FM-20 | A grant revoked while the workload runs | Stops taking effect within the stated bound. For a person's role binding the bound is the credential's lifetime, ten minutes ([D-33](adr/0033-credential-format-and-keys.md)). For a workload's own grants **the bound is unset** ([G-20](ADR.md#g-20)); the test measures and reports it until one is agreed. A workload's reading of EHOS's people directory is decided at each call, so a withdrawn agreement refuses the next call ([D-81](adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)) |
| FM-21 | Any refusal | Leaves an audit record with principal, command, contract version and outcome. A credential EHOS's API refuses before any route decides, a workload's refused read of the people, a refused check of what people may do, and a person's refused read or change of secrets, of an environment template's role entries or people agreement, or of a data session ([#1606](https://github.com/EmpoweredHouse/eh-os/issues/1606)), a session id that names no session included, and a refused tunnel to a data session that exists, leave one up to 60 a minute for each key the refusal is counted against, the rest refused unrecorded ([D-145](adr/0145-a-credential-refused-before-a-route-decides-and-a-workload-s-refused-reads-of-the-people-are-recorded-up-to-60-a-minute-and-past-that-refused-unrecorded.md), [D-169](adr/0169-a-person-s-refusals-at-secrets-and-at-an-environment-template-s-role-entries-and-people-agreement-are-recorded-up-to-60-a-minute-a-missing-capability-counted-apart-from-a-refusal-in-a-decision.md), [D-193](adr/0193-a-person-s-refusals-at-a-data-session-are-recorded-up-to-60-a-minute-as-d-169-bounds-them-a-missing-capability-counted-apart-from-a-refusal-in-a-decision.md), [D-195](adr/0195-a-refused-tunnel-to-a-data-session-is-recorded-up-to-60-a-minute-for-each-session-and-an-id-that-names-no-session-as-d-193-records-a-name-that-is-not.md)); a tunnel whose session id names no session is not recorded, as a credential that names nobody is not ([D-46](adr/0046-audit-records-own-account-links-and-api-refusals.md)); an exchange refused before its repository is known is counted ([D-110](adr/0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md)) |

#### Environments and promotion

From [Part 5](architecture/operation.md).

| ID | Attempt | Asserted behaviour |
| --- | --- | --- |
| FM-22 | An ephemeral workload publishes to or subscribes on production's bus | Refused by the bus adapter, not by convention |
| FM-23 | An ephemeral environment resolves a secret name production also uses | Gets its own value, never production's |
| FM-24 | Any principal, including one with every permission, reads a secret back through the console, CLI or API | Sees configured, version and last rotation; never the value |
| FM-25 | A secret is rotated while a workload is pinned to the previous version | The pinned workload keeps running |
| FM-26 | A rebuilt artifact with the same version and a different digest is promoted | Refused; promotion moves a digest, not a version |
| FM-27 | A candidate that passed against Sales v2 is promoted where a reader still depends on Sales v1 | The collision check runs again at promotion and blocks it, from the names and versions the applications' graph documents declare ([D-132](adr/0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md)) |
| FM-28 | A workload asks for a kind of infrastructure the environment cannot bind | Deployment refused, not discovered broken at boot |
| FM-29 | The secret backend is down ([D-99](adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)) | Running workloads serve and restart; setting, rotating and deploying a workload that declares a secret wait or are refused with a clear message; nothing reads a value from anywhere else |

#### The ingress controller

| ID | Failure | Asserted behaviour |
| --- | --- | --- |
| FM-30 | One client address, or several together, open as many connections to the ingress controller as they can ([D-229](adr/0229-the-ingress-controller-holds-at-most-64-https-connections-from-one-client-address-and-280-from-all-together-so-no-number-of-addresses-can-take-it-out-of-memory.md)) | Each address gets 64 connections on port 443 and 16 on port 80, and all addresses together 280 on port 443; the ingress controller closes the next connection at once and logs its address, stays within its memory and does not restart, and serves a new address once the connections close (`test/cluster/ingress_bounds_test.exs`, in the load tier). The test's connections carry no request: the cost of full connections is D-229's measurement |

### A.3 Testing the checkers

Every check EHOS gives a client's project must have been seen to fail. For each one, the repository
keeps a known-bad input and the exact failure it must produce.

| Check | Known-bad input |
| --- | --- |
| Compile gates | A rule with no example · an event with no process · a process with no run identity · a process with no accountable owner ([D-18](ADR.md#d-18)) · a command declared outside its application's namespace ([C-2](ADR.md#c-2)) · competing handlers for one event · a backward edge in the event graph · generated documentation that drifted from the contract |
| Denial helper ([D-43](adr/0043-verifier-as-built-authorizes-in-the-engine.md)) | A declared capability with no entry, and an entry point that lets a credential without the capability reach the engine: `assert_every_entry_refuses/2` fails on each |
| Composition, [C-1](ADR.md#c-1)–[C-4](ADR.md#c-4) | One pair of contracts per class, each of which must block a deployment |
| Composition, [C-5](ADR.md#c-5) | Two contexts claiming the same business event: surfaced as a candidate pair for a person, **never** reported as a failure |
| Requested versus granted | A release that asks for one more capability than its predecessor |
| `ehos.yaml` | A hostname, a connection string, a secret value, a claim of a grant: each rejected with a message naming the line |
| Edition line ([D-20](ADR.md#d-20)) | A Community build with an Enterprise import: fails in isolation |

Two rules. A new check lands together with its bad input; a check that has none is not counted as a
check in any evidence record. And there is no bad input for a modelling judgement — whether
something should be an event, or whether a module should split. The harness stays out of those,
because a checker with opinions about judgement gets disabled, and takes the right checks with it.

---

## B. Detection

The report makes claims about a running process. We can only test those claims where we know the
truth, so we create the truth: take a correct application, change it in a known way, and check that
the report says exactly what was changed, to exactly the right person.

This is bet 2 in [ADR.md](ADR.md#bets) measured before a client is involved, and P-9 in executable
form. It is also the demonstration of the product: make a plausible change, deploy it, show the
report catching it.

### B.1 What a correct report distinguishes

The six outcomes from [declared against observed](architecture/evidence/conformance.md), each with the person
[who gets told](architecture/evidence/who-gets-told.md) says it goes to.

| Outcome | Goes to |
| --- | --- |
| Happened as agreed | No finding |
| Agreed, never attempted | Developer, when code decides the step; process owner, when only a person may perform it |
| Attempted, and failing | Developer |
| Happening, never agreed | Developer, with a contract change as one possible resolution for the owner to approve |
| Nothing has run at all | Process owner, as a question, never as a pass |
| Work is still waiting | The installation administrator; not a breach |

[D-13](ADR.md#d-13) still names four states. The architecture has six, and the tests use six.

### B.2 The drift catalogue

Each case starts from the clean reference application and changes one thing.

| ID | Injected change | Expected report |
| --- | --- | --- |
| DR-01 | None; every declared path exercised | Every path happened as agreed, zero findings. The false-alarm baseline |
| DR-02 | A declared step removed from the code (the invoice is never issued) | Agreed, never attempted · developer |
| DR-03 | A declared step raises on every run | Attempted, and failing · developer |
| DR-04 | A transition the contract does not declare added in code | Happening, never agreed · developer |
| DR-05 | A step only a person may perform is not performed | Agreed, never attempted · process owner |
| DR-06 | No run in the period | Nothing has run at all, not "fine" |
| DR-07 | A process that should have started and did not | **Not detectable until EHOS tells the engine what should have started** ([G-7](ADR.md#g-7), roadmap "Safe change"). Recorded as unrun, with that reason |
| DR-08 | A declared external dependency unavailable during runs | Suspended, not in breach |
| DR-09 | A consumer stopped, work queued | Work is still waiting · the installation administrator |
| DR-10 | An assertion broken in 1 run of 40 | Violation reported with its frequency, 1 of 40 |
| DR-11 | The contract changes mid-period, removing a path | Runs before the change judged by the old version, runs after by the new; behaviour legitimate in March is not drift for March |
| DR-12 | Malformed entries, out-of-order timestamps, clock skew across the boundary | Reported as unverifiable for the affected runs, never folded into pass or fail |
| DR-13 | Any case above | The report names the contract version it evaluated and the engine version that computed it ([G-12](ADR.md#g-12)) |

### B.3 What is measured

- **Classification.** Every case lands in its expected outcome with its expected recipient. A case
  in the wrong outcome is a failed test, and this suite fails the build. The rule that conformance
  never blocks anything applies to a client's findings, not to our tests of the engine that produces
  them.
- **False alarms on DR-01**: zero, or the build fails.
- **False alarms on a realistic log**: measured, not asserted. Each one is classified by cause and
  reported with the evidence record, against a threshold written down before the run. Stage 1 uses
  the prototype's real-engagement contracts with a realistic log; later stages use the pilot's.
- **Volume.** The catalogue is rerun at realistic volume, and the evaluation time recorded. No target
  exists yet, because cadence and volume are unset in [Sizing](ADR.md#sizing).

**The catalogue is written by someone who did not write the engine.** The prototype's tests checked
what its author expected, and the first end-to-end demo on seeded data found two defects that
hundreds of those tests had not. A catalogue written by the engine's author inherits the same blind
spots.

---

## C. Value

### C.1 Product evals

The product evals in [REQUIREMENTS.md](REQUIREMENTS.md) close stages when a pilot exists. They are
not automated and do not replace A or B.

**Before:** name the user and their role from [VISION.md](VISION.md#users-and-jobs). Where the eval
names a business user, that is a real person in the role, not a team member playing it. Write the
task in the user's words, not the system's. Record the baseline.

**During:** no hints, no interventions, no fixing the environment mid-run. Record every point where
the user stopped, asked, or did something other than what the design expected.

**After:** time to completion, whether the job was completed unaided, what confused them, what
evidence the platform produced, and what the run did not cover.

**An eval reports what it did not verify.** A run that demonstrated only the happy path says so.
[PE-04](REQUIREMENTS.md#pe-04) makes this explicit for consistency checking, and the same standard
applies to every eval.

### C.2 The bets

Four of the five bets in [ADR.md](ADR.md#bets) are measured here. The fourth, whether a
certification body accepts an inherited claim, is a conversation rather than a test.

| Bet | Measure | When |
| --- | --- | --- |
| 1 · A process owner reads and corrects examples | Corrections per workshop, at approval. Thirty examples and zero corrections means nobody read them | Every workshop |
| 2 · Declared versus observed is signal | False alarms on a real log, classified by cause | First real log, then continuously |
| 3 · The contract can stay thin | Forms and shapes written by hand more than once, which generation should have produced | Every application |
| 5 · One bounded process generalises | Extensions to the contract language needed to express the second application | Second application |

One more measure matters more than any of these and cannot be taken at a gate: **the number of times
the contract caught a change that silently broke the process.** Somebody edits code months later,
tests are green, monitoring is green, and the report says the process is broken. It accumulates
slowly, and it is the honest evidence that the product is worth what it costs.

---

## Where it runs

| Where | What | Notes |
| --- | --- | --- |
| Locally | A.1, A.2 except environment rows, A.3, B.2 | One command, the same one CI runs. People and agents building EHOS run the same thing |
| CI, every change of code | Everything above | Real PostgreSQL, real relay. The cluster tests run on a pull request that is ready and touches what they install or run, which waits for them first ([D-176](adr/0176-a-required-cluster-gate-holds-a-pull-request-that-touches-what-cluster-installs-or-runs-until-its-cluster-passes-and-its-merge-starts-cluster-on-main.md), [D-200](adr/0200-ci-runs-a-job-only-where-its-result-is-read-and-a-cluster-shard-repeats-less-of-its-setup.md)); on `main` after such a merge, each night, and when started by hand ([D-74](adr/0074-ci-runs-the-cluster-job-once-per-ready-pull-request-that-changes-code.md)). A flaky test is a failing test; a quarantined test is reported as blocked, not omitted |
| Ephemeral environment | FM-22 to FM-28, composition checks | Created for the run, destroyed after; never production bindings |
| A server made from nothing, in CI by hand | Stage 10's checks: from nothing to an application serving, timed; the provider's firewall from outside; P-7 and FM-11; a restart; G-23 measured | The Server check workflow, `mix ehos.server.check`, started by hand only, the server removed after every run ([D-85](adr/0085-a-ci-job-started-by-hand-makes-a-server-from-nothing-with-the-cloud-s-credentials-in-a-protected-environment-and-always-removes-it.md)). Its secrets are in the `server-check` environment ([INSTALLING.md](INSTALLING.md#the-server-check-in-ci)). It installs a release by version with the released `ehosctl`, and can upgrade it to a later one ([D-95](adr/0095-the-server-check-installs-a-release-of-ehos-with-the-released-ehosctl-not-a-commit-s-build.md)). A result counts as evidence only with its run, the versions of EHOS and `ehosctl`, and the job's summary |
| Realistic log | B.3 false-alarm rate, volume | Once per stage, with the threshold set beforehand |
| Pilot | C | With the named users |

No test reaches a network outside the fixture. A test that needs the internet is testing the
internet. The server check is not a test of the suite: its fixture is a server in a cloud, and the
internet is part of what it checks.

Two cluster tests are an exception: `test/cluster/application_egress_test.exs` and
`test/cluster/utility_service_test.exs`. Each shows that a workload reaches a host outside the
installation that it names, through its own proxy. Only a real host outside proves it, so each test
reaches `example.com`. If the internet, the DNS of the CI runner or `example.com` fails, these tests
fail, and EHOS can still work. Read such a failure before you take it as a defect of EHOS. The
other half of each test needs no internet: the proxy refuses `www.iana.org` before it resolves the
name. If these tests fail in CI for that reason, a fixture inside the cluster replaces
`example.com`.

---

## Evidence

Each stage produces an evidence record in the repository:

| Item | Detail |
| --- | --- |
| Build identity | Commit, and the artifact digest if one was produced |
| Versions | Contract versions in force, engine version |
| A results | P-1–P-9, FM-xx and the A.3 corpus by ID: pass, fail, blocked, unrun, each unrun one explained |
| B results | The drift catalogue by ID, the false-alarm rate on the realistic log with its causes, the threshold it was measured against |
| C results | Which product evals ran, with whom, what was learned, what was not verified; bet measures |
| Deviations | Any threshold changed, with the reason and who decided |

Evidence is cited by build, never by date. "It worked in the demo" is not evidence. "DR-01 to DR-13
pass on build `abc1234`, engine `0.4.1`, false-alarm rate 2 of 310 on the Stage 1 log" is.

---

## What closes each stage

Stages are from [ROADMAP.md](ROADMAP.md). A stage closes when its "done when" holds and these are in
its evidence record.

| Stage | Required |
| --- | --- |
| 1 · Prove the engine | B.2 complete, except DR-07 recorded as unrun · catalogue authored by someone other than the engine's author · false-alarm rate on a realistic log · P-1, P-8 · FM-01, FM-10 · A.3 compile gates · CI green from a clean build |
| 2 · Reshape for integration | A test that creates an empty project from a clean checkout, adds the engine as a dependency, declares one contract and gets a report, with nothing copied by hand · P-2 · correlation across an application boundary (P-8) |
| 3 · EHOS skeleton | CI green from a clean checkout, building the image by digest · the D-26 role checks: each role starts alone, and the governance plane's service account is refused a pod, a secret and a network policy |
| 4 · Identity and the console | FM-16, FM-19, FM-21 · P-6 for one environment · a credential accepted with a grant and refused without, while the governance plane is stopped |
| 5 · The first deployment | P-7 for one application · FM-11 · FM-28 · the deployed workload runs the recorded digest |
| 6 · Application template | The Stage 2 empty-project test, run from the template · P-2 · a second application generated with its example contract, passing CI and deployed through EHOS by a person following the golden path alone, every question it had to ask recorded and answered |
| 7 · `ehosctl` | P-4 for CLI and API, for every action of the console · the `ehos.yaml` corpus in A.3 · a refusal through the CLI leaves the same record as through the API (FM-21) · `installation` refused and recorded without a platform capability (D-82) · the confirmations of [D-87](adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md) |
| 8 · Environments and promotion | FM-22 to FM-29 · P-6 across environments · P-3 across workloads · FM-24 |
| 9 · Browser sign-in | FM-16, FM-19, FM-20 and FM-21 through a browser session · the OpenID Foundation's suite as [D-66](adr/0066-pkce-stays-required-and-the-conformance-gate-runs-the-basic-modules-with-private-key-jwt.md) words gate 3: the Basic OP modules with `private_key_jwt` and the Config OP plan, with its named expected failures · the tests in [D-64](adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md)'s and D-66's *Confirmation* |
| 10 · The first installation outside the local cluster | P-7 and FM-11 on the server's installation · the deployed workload runs the recorded index digest on an arm64 node · the server, EHOS and the deployed application recreated from nothing by the documented commands, and the application serving again · G-23 measured on the server's network policy controller · the confirmations of D-77, D-78 and D-79 |
| 11 · The people directory | FM-20 for a workload's reading of the directory, refused at the next call · FM-21 for the people API's refusals · P-4 for the people API and the console · P-6 for `needs.people` across environments · P-7 with D-81's one exception |
| 12 · Servers on AWS and GCP | `mix ehos.tofu.check` validates `deploy/tofu/aws` and `deploy/tofu/gcp` in CI · unit tests of `Ehos.Dev.Server` for each provider's module, credentials and replacement refusal · the confirmations of D-83 as far as CI reaches, the real runs on each provider an open issue |
| 13 · `ehosctl` for the operator | [D-92](adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md)'s confirmation · the server check ([D-85](adr/0085-a-ci-job-started-by-hand-makes-a-server-from-nothing-with-the-cloud-s-credentials-in-a-protected-environment-and-always-removes-it.md)) driven by the released `ehosctl`, installing the previous release by version and upgrading to the newest · the Cluster job installing the newest release and upgrading to the build under test · a downgrade refused · every platform command listed with its plane and kept from the sign-in code ([D-87](adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)) · `doctor` refusing a missing or wrong tool |
| 14 · Reaching an application's data through EHOS | FM-16 and FM-21 for opening a database session and a tunnel, through the console, the API and `ehosctl` (P-4) · FM-20 for a session: a capability removed while it is open ends it within fifteen seconds · a session's credential refused after it expires, its open connection ended · a session role can neither create a table nor read another schema (P-3) · no password in EHOS's database, logs or audit record · D-116's and D-171's confirmation |
| 15 · Logs and traces through EHOS | FM-10 on a cluster: an application serves and commits with the collector and the store stopped · FM-16, FM-20 and FM-21 for reading an application's logs, through the console, the API and `ehosctl` (P-4) · a version that fails at start read through EHOS · EHOS's own logs read with `ehos.platform_telemetry.read` alone ([D-102](adr/0102-an-application-s-logs-are-read-through-a-role-of-their-own-bound-per-application-and-the-platform-operator-reads-only-ehos-s-own.md)) · a workload claiming another application's name lands in its own tenant · the collector's and the store's memory within the chart's limits over a run of `telemetry_soak_test.exs` · the rest of [D-93](adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md)'s confirmation |
| 16 · The landscape of applications | D-123's confirmation · FM-21 for a deployment refused for its graph documents, through the API and `ehosctl` · P-4 for reading a landscape through the API and `ehosctl`, and the console's page checked by hand: the same applications drawn and named for the same reader · a reader shown no box, contract or name of an application they may not open, beside the picture included · the console's landscape page draws it and raises no violation of its content security policy, checked by hand in a browser |
| Second application | FM-01 to FM-09 in full · the second Delivery implementation · C-1 to C-4 in A.3 · [PE-03](REQUIREMENTS.md#pe-03), [PE-06](REQUIREMENTS.md#pe-06) · bet 5 |
| Safe change | DR-07 · C-5 surfaced, not failed · [PE-04](REQUIREMENTS.md#pe-04) including what the platform cannot check |
| Running without us | P-7 · FM-11 to FM-15 · FM-20 with an agreed bound |
| Pilot | C.1 for the evals the pilot's jobs require · C.2 · the false-alarm rate on the pilot's log |

## Requirements

Where each requirement is proven. Traceability to the design is in [ADR.md](ADR.md#traceability).

| Req | A and B | C |
| --- | --- | --- |
| [REQ-01](REQUIREMENTS.md#req-01) | P-4, P-6, P-7 · FM-16–FM-21 | [PE-01](REQUIREMENTS.md#pe-01) |
| [REQ-02](REQUIREMENTS.md#req-02) | A.3 compile gates · B.2 | [PE-02](REQUIREMENTS.md#pe-02) · bet 1 |
| [REQ-03](REQUIREMENTS.md#req-03) | FM-01–FM-09 · P-3 | [PE-03](REQUIREMENTS.md#pe-03) |
| [REQ-04](REQUIREMENTS.md#req-04) | A.3 composition · FM-27 · DR-11 | [PE-04](REQUIREMENTS.md#pe-04) |
| [REQ-05](REQUIREMENTS.md#req-05) | — | [PE-05](REQUIREMENTS.md#pe-05), when a second company exists |
| [REQ-06](REQUIREMENTS.md#req-06) | FM-04, FM-07, FM-08 | [PE-06](REQUIREMENTS.md#pe-06) |
| [REQ-07](REQUIREMENTS.md#req-07) | — | [PE-07](REQUIREMENTS.md#pe-07), when a pilot asks for it ([G-15](ADR.md#g-15)) |
| [REQ-08](REQUIREMENTS.md#req-08) | P-4 | [PE-08](REQUIREMENTS.md#pe-08) |
| [REQ-09](REQUIREMENTS.md#req-09) | Each seam exercised by a second implementation · FM-20 | [PE-09](REQUIREMENTS.md#pe-09) |
| [REQ-10](REQUIREMENTS.md#req-10) | — | [PE-10](REQUIREMENTS.md#pe-10) |
| [REQ-11](REQUIREMENTS.md#req-11) | FM-22–FM-28 | [PE-11](REQUIREMENTS.md#pe-11) |
| [REQ-12](REQUIREMENTS.md#req-12) | P-2 · the Stage 2 empty-project test | [PE-12](REQUIREMENTS.md#pe-12) · bet 3 |
| [REQ-13](REQUIREMENTS.md#req-13) | — | Not tested. [D-03](ADR.md#d-03) removed the stream as a data product; the requirement needs a user need before a test |
| [REQ-14](REQUIREMENTS.md#req-14) | P-4 for the console | [PE-14](REQUIREMENTS.md#pe-14), blocked on [G-8](ADR.md#g-8) |

## What we deliberately do not test yet

Named so that their absence is a decision.

- **Performance and capacity.** No volume is known, so no target exists. Owed before the first
  production deployment, not before Stage 1.
- **Query authorization beyond one scope field.** Rows narrowed by one field get a generated denial
  test ([D-40](adr/0040-queries-in-the-contract-with-scope.md)). Rules over several fields and
  field-level access are the application's, and the platform offers nothing to test them against
  ([G-9](ADR.md#g-9)). This is the largest untested surface in the plan, and it is untested because
  it is undesigned.
- **Adversarial security testing.** A penetration test against a system with a known unguarded path
  ([G-1](ADR.md#g-1), [G-19](ADR.md#g-19)) measures nothing.
- **Runtime isolation between modules** in one workload. Not tested because it is not claimed
  ([non-claims](ADR.md#non-claims)).
- **Migration behaviour at production volume.** No environment reproduces it; expand/contract is a
  convention, not a check ([G-5](ADR.md#g-5)).
- **Upgrade and rollback of the platform itself.** Distinct from an application's, and owed before
  anything is installed at a client.
- **Freshness of workshop material.** Nothing verifies it ([G-11](ADR.md#g-11)); it is refreshed at
  each workshop rather than appended to.
- **Quality of generated code.** Out of scope by premise.
