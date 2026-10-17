# EHOS decisions and open work

How the platform works is in [ARCHITECTURE.md](ARCHITECTURE.md). This file is the record behind it
and the list of what is still missing. Nobody reads it start to finish — you arrive at a `D-xx`,
`G-xx` or `C-x` from somewhere else, read that entry, and leave.

| Looking for | Section |
| --- | --- |
| Why a choice was made, and what it beat | [Decisions](#decisions) |
| What could turn out to be untrue | [Bets](#bets) |
| What we are careful not to claim | [Non-claims](#non-claims) |
| What is unresolved, and what it blocks | [Known gaps](#known-gaps) |
| Numbers the design assumes, and which are unset | [Sizing](#sizing) |
| Which requirement is covered by what | [Traceability](#traceability) |
| Company-wide rules: the idea, and why it left the core | [Company-wide rules and compliance](#company-wide-rules-and-compliance) |

---

## Bets

Five things could be untrue. Each would be fatal in a different way; this is the list to argue with.

1. **A real process owner reads examples and corrects them.** If examples end up written by
   developers alone, the contract is a test suite with a signature on it and the product has no
   authority behind it. Measurable from the first workshop: thirty examples and zero corrections
   means nobody read them.
2. **The declared-versus-observed difference is signal, not noise.** If the first report opens on
   fifty false positives, nobody opens the second one. Partially measured on the prototype at low
   volume, unproven at a client's volume.
3. **The contract can stay thin because generation has a second input.** [D-11](#d-11) and
   [D-15](#d-15) assume that a command's name, process, emitted events and permitted principals are
   enough for capabilities and conformance, while shapes and screens are generated from workshop
   material instead. If that material proves too thin or too stale, the pressure returns to declare
   parameter types in the contract, and the contract grows into an interface definition language with
   worse tooling. The early warning is writing the same form by hand three times.
4. **A certification body will accept an inherited claim.** [D-09](#d-09) carries the lead commercial
   argument, and its second step assumes an application can inherit compliance from a certified
   environment. Nobody on the team knows whether that is true, and the staging exists so that a no
   does not take the whole promise with it. Falsifiable cheaply, by asking one professional, and that
   conversation should happen before the claim is made to a client.
5. **One bounded process generalises.** If the process abstraction is wrong, with processes that nest
   or one event belonging to two, every contract written afterwards compounds the cost.

## Non-claims

Each of these has been read into a version of this proposal at some point.

- **Nothing about the quality of generated code.** The premise is that it is of unknown quality.
- **No runtime isolation between modules.** A shared runtime is not a security boundary; module
  boundaries are a compile-time modularity mechanism.
- **No compliance certification.** The platform reports which obligations are enforced and which are
  not. It does not certify a company's operating model or its applications.
- **No universal business model.** Applications share cooperation rules, not a shared schema.
- **No moat from domain-driven design or event-driven architecture.** Both are commodity. The
  contract and the conformance comparison are the parts that are not.
- **No queryable cross-application history.** Integration events carry what a consumer needs to
  react; history comes from the owning application's API.
- **Nothing here authorises** a distributed runtime, a marketplace, a sandbox for untrusted code, or
  autonomous application generation.

## Known gaps

Verified gaps, not aspirations. Each blocks something named, and each needs a decision before the
milestone that depends on it. None is resolved by this document. `G-16` through `G-20` were opened by
building the structural model in [Blocks](architecture/ARCHITECTURE-legacy.md#where-the-pieces-physically-are): they are places where a block, a store or an enforcement point
is required by something already decided and does not exist.

| # | Gap | Blocks | Needed by |
| --- | --- | --- | --- |
| <a id="g-1"></a>G-1 | **Egress control.** Nothing constrains where a workload's outbound traffic can go. *Narrowed by [D-55](adr/0055-operator-realises-environments-and-deployments.md):* each environment denies a workload's egress by default and lets through only its own namespace, DNS, the ingress controller, the log collector and its bound data resources, so a call to anything outside the installation is refused; what stays open is a governed way to let through an external dependency the contract declares. A call to another application is governed, because it arrives at a declared command and carries an identity. A call to anything outside the platform is not, because the far end is not ours. That makes the model and integration gateways in [Seams](architecture/ARCHITECTURE-legacy.md#what-must-stay-replaceable) conventions rather than controls, and makes the granted capability set a description of what an application asked for rather than of what it can reach. The allowlist is derivable rather than hand-written: the `external` dependencies a contract declares, plus the capabilities granted to it. Enforcement belongs in the network layer, because enforcement inside an application is bypassed by that same application. | [REQ-01](REQUIREMENTS.md#req-01), [REQ-07](REQUIREMENTS.md#req-07) | First workload that calls anything outside the platform |
| <a id="g-2"></a>G-2 | **Identity propagation.** No mechanism defines how a runtime identity reaches a target operation and is verified there. | [REQ-01](REQUIREMENTS.md#req-01), [REQ-09](REQUIREMENTS.md#req-09) | Governed-operations milestone |
| <a id="g-3"></a>G-3 | **End-user delegation.** Acting on behalf of a named person across an application boundary is named in the vision and designed nowhere. [ARCHITECTURE.md §2.5](architecture/ARCHITECTURE-legacy.md#25-how-it-is-reached) closes the two cases that are decided — a caller is authenticated, never self-asserted, and nothing in a call names who is calling ([D-31](adr/0031-roles-and-the-union-credential.md)) — which leaves this one exactly where it was: when one principal legitimately acts for another, nothing says how that is authorised, nor that the record must name both of them. It is reached from a second direction by a frontend that serves several applications on behalf of a logged-in person ([D-22](#d-22)). | [REQ-01](REQUIREMENTS.md#req-01), [REQ-08](REQUIREMENTS.md#req-08) | Two-application milestone |
| <a id="g-4"></a>~~[G-4](#g-4)~~ | ~~Capability taxonomy.~~ Closed by [D-15](#d-15): capabilities are derived from declared commands, and namespace ownership is a check on the declaration. Kept so the number is not reused. | — | — |
| <a id="g-5"></a>G-5 | **Migration risk at production volume.** [D-16](#d-16) gives migrations a place in the lifecycle and an ephemeral environment to fail in. It does not de-risk the migration itself: seeded data is not production data. Expand/contract is the mitigation and is currently a convention, not a check. | [REQ-04](REQUIREMENTS.md#req-04), [REQ-11](REQUIREMENTS.md#req-11) | Environments milestone |
| <a id="g-6"></a>~~[G-6](#g-6)~~ | ~~Retention and rebuild.~~ Closed by [D-03](#d-03): the stream is not a data product, history comes from the owner's API, and there is no rebuild-from-the-beginning promise to bound. What remains is whether [REQ-13](REQUIREMENTS.md#req-13) had a user need behind it at all, which is a founder question, not a gap. | — | — |
| <a id="g-7"></a>G-7 | **Stalled-process detection.** Detecting a process that never started is harder than detecting drift in what did run, and is the mechanism the product exists for. Not built in the prototype. *Partly built in eh-os-contract:* a process's deadline and how long each run took are reported; a run that never started cannot be seen from the application's log, and waits for EHOS to say which runs should exist ([declared against observed](architecture/evidence/conformance.md)). | [REQ-02](REQUIREMENTS.md#req-02), [REQ-04](REQUIREMENTS.md#req-04) | Contract-and-evidence milestone |
| <a id="g-8"></a>G-8 | **Console conventions, terminology and the shared design system.** [REQ-14](REQUIREMENTS.md#req-14) binds the console to a sibling product's conventions, and [D-22](#d-22) makes a shared design system the mechanism that keeps application frontends consistent. Neither exists in this repository. Three parts with different urgency: terminology sets now, in CLI output, error messages and documentation; the design system is needed by the first generated frontend; visual design of the console can wait for its milestone. *Console design addressed by [D-42](adr/0042-console-design-system-vendored-copy.md), superseded by [D-72](adr/0072-the-design-system-is-a-library-ehos-design-kept-in-ehos-tools.md):* the EmpoweredHouse design system becomes the package `ehos_design` in ehos-tools, refreshed from Claude Design in one direction. Generated applications import it as their default look, and the console moves to it from the copy D-42 kept in this repository. *Terminology closed by Stage 7's step 1 ([#314](https://github.com/EmpoweredHouse/eh-os/issues/314)):* the glossary in [ARCHITECTURE.md](architecture/ARCHITECTURE-legacy.md#the-words-it-uses) is what the console and `ehosctl` print, and [refusals.md](refusals.md) gives every refusal its kind and its sentence. | [REQ-14](REQUIREMENTS.md#req-14), [REQ-08](REQUIREMENTS.md#req-08) | Terminology: M0. Design system: first frontend. Console design: console milestone |
| <a id="g-9"></a>G-9 | **Query authorization.** [D-15](#d-15) deliberately leaves row-, tenant- and field-level read authorization to the application, and the platform offers it no mechanism, no convention and no test. This is the surface where data actually leaks. *Partly closed by [D-40](adr/0040-queries-in-the-contract-with-scope.md) (proposed):* rows narrowed by one field, compared for equality with values a role binding carries, have a mechanism, a convention and a generated denial test. Rules over several fields, tenant rules that are not one field, and field-level rules stay open. | [REQ-01](REQUIREMENTS.md#req-01), [REQ-08](REQUIREMENTS.md#req-08) | Governed-operations milestone |
| <a id="g-10"></a>G-10 | **Semantic conflict detection ([C-5](#c-5)).** Two contexts claiming the same business fact cannot be detected by diffing specifications. Candidate pairs can be surfaced; deciding is a modelling judgement. No mechanism proposed. | [REQ-03](REQUIREMENTS.md#req-03), [REQ-04](REQUIREMENTS.md#req-04) | Two-application milestone |
| <a id="g-11"></a>G-11 | **Workshop material has no verifier.** [D-11](#d-11) makes it the second input to generation, but nothing checks it against reality. It goes stale, and generation quality then degrades with no signal. The conformance layer still catches behavioural drift, so this is a slow cost rather than a failure, but the material has to be refreshed at each workshop rather than appended to. | [REQ-12](REQUIREMENTS.md#req-12) | Second workshop with the same client |
| <a id="g-12"></a>G-12 | **Report semantics are versioned only by accident.** The conformance report is a calculation, and what counts as drift has already been corrected several times in the prototype. Two clients on two engine versions can get different answers to the same question, and the report is evidence for an auditor. The report must carry the engine version that computed it beside the contract version it evaluated. *Partly met in eh-os-contract:* every report carries the version of the engine that computed it, and a contract's report the contract version in force and how many facts came from earlier ones; comparing reports across versions stays with [G-18](#g-18). | [REQ-04](REQUIREMENTS.md#req-04), [REQ-07](REQUIREMENTS.md#req-07) | Before a second client runs a different engine version |
| <a id="g-13"></a>G-13 | **Outward authentication.** EHOS is an extension of a client's existing landscape, not a standalone system: it has to authenticate to their SCADA, ERP or line-of-business systems, per integration and often per site. Nothing in the architecture covers the direction outward; every identity decision so far governs traffic coming in. | [REQ-09](REQUIREMENTS.md#req-09), [REQ-01](REQUIREMENTS.md#req-01) | First integration with a client system |
| <a id="g-14"></a>G-14 | **Where the event log lives, and who may read which events.** The prototype keeps events in the application's own database. If they move to a shared log so that history is queryable across applications, read access has to be governed per event: an event carrying an amount cannot be readable by an application that may not see amounts. Keeping them application-local avoids that but leaves cross-application history with no home. *Narrowed by [D-41](adr/0041-integration-events-publish-consumes-and-inbox.md) (proposed):* the log stays application-local, and a foreign event never enters a receiver's domain log. A run across two applications is correlated by `correlation_id` and assembled by EHOS. How EHOS assembles it without log data crossing the boundary ([G-18](#g-18), P-3) is what stays open. | [REQ-03](REQUIREMENTS.md#req-03), [REQ-13](REQUIREMENTS.md#req-13) | Two-application milestone |
| <a id="g-15"></a>G-15 | **Organization rules have no mechanism.** [D-21](#d-21) states that every contract inherits the company's standards. Nothing says what that is — a declaration, an admission check, or a generated addition to each contract — and no prior work covers it, including the research repository. This is why the topic was removed from the core document; the reasoning and the part worth building first are in [Company-wide rules and compliance](#company-wide-rules-and-compliance). | [REQ-07](REQUIREMENTS.md#req-07) | Before certification is promised |
| <a id="g-16"></a>G-16 | **Subscription authorization has no enforcement point in v1.** [Security model](architecture/ARCHITECTURE-legacy.md#44-where-a-permission-actually-stops-something) places it at the stream, which presumes a transport with an access model — a broker's accounts and subject permissions. [D-03](#d-03) puts a transactional outbox and an in-process relay in v1 and a durable broker behind a seam, so in v1 there is no stream to enforce at. Either the relay enforces it, or the subscription surface is ungoverned until the broker arrives, and the second is a claim that must not be made to a client. *Designed by [D-41](adr/0041-integration-events-publish-consumes-and-inbox.md) (proposed):* the transport adapter, EHOS's implementation of `EhOsContract.Bus` running in the data plane, delivers only along `<name>.subscribe` grants per environment. Still open: what carries a message between two containers. A table in EHOS's database is ruled out by P-7. HTTP between relays and NATS JetStream remain, for their own record. | [REQ-03](REQUIREMENTS.md#req-03), [REQ-01](REQUIREMENTS.md#req-01) | Two-application milestone |
| <a id="g-17"></a>G-17 | **An approval has no store.** [ARCHITECTURE.md §4](architecture/ARCHITECTURE-legacy.md#55-how-a-change-reaches-production) places the approval at promotion, after a named role has opened the link and watched the candidate run, which answers *when* and *by whom*. What is still missing is where the fact "this role approved this contract version and this artifact digest, on this date" is written, and how it is audited afterwards. The whole product claim, that the deployed system still does what the company *agreed*, rests on that record. A git commit is not it: a merge records a developer's judgement about code, and this needs a business role's judgement about meaning. | [REQ-02](REQUIREMENTS.md#req-02), [REQ-07](REQUIREMENTS.md#req-07) | M1, with the first approved contract |
| <a id="g-18"></a>G-18 | **Where conformance is computed, and where its results live.** The engine runs inside the client runtime as a library ([Blocks](architecture/ARCHITECTURE-legacy.md#where-the-pieces-physically-are)). Three consequences are undesigned: the engine version is an application's dependency version, so two applications in one installation can evaluate drift differently; upgrading the engine requires redeploying client applications; and a company-level report ([D-20](#d-20)) must reconcile results computed by several engine versions. The alternative — an engine in EHOS — requires log data to cross the boundary, which P-3 and [Blocks](architecture/ARCHITECTURE-legacy.md#where-the-pieces-physically-are) currently forbid. | [REQ-04](REQUIREMENTS.md#req-04), [REQ-02](REQUIREMENTS.md#req-02) | Before a second application reports conformance |
| <a id="g-19"></a>G-19 | **Ingress has a responsibility but no mechanism.** [ARCHITECTURE.md §5](architecture/ARCHITECTURE-legacy.md#57-how-the-platform-itself-is-operated) assigns EHOS the job: it decides which workloads are reachable from outside and at what address. Nothing says what enforces it — a gateway as a network component, a reverse proxy configured from the registry, or per-workload exposure — nor how a caller's identity travels to the command entry point and is verified there. [ROADMAP.md](ROADMAP.md) excludes a gateway from v1 while stating that everything so excluded is in the target model, which it is not. This is the component [G-2](#g-2) refers to, so the two are answered together or neither is. *Narrowed by [D-55](adr/0055-operator-realises-environments-and-deployments.md), [D-62](adr/0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md) and [D-69](adr/0069-an-application-signs-people-in-only-when-its-ehos-yaml-declares-sign-in.md):* each public entry gets one address under its environment, with its own certificate, through the installation's ingress controller, and a person's credential is checked by the application it reaches ([D-43](adr/0043-verifier-as-built-authorizes-in-the-engine.md), [D-88](adr/0088-a-sign-in-s-granted-set-is-the-client-s-own-application-and-every-application-its-side-agreed-to.md)). What stays open is EHOS deciding what may be exposed, exposure outside the installation, any gateway, and an application's identity reaching another ([G-2](#g-2)). | [REQ-01](REQUIREMENTS.md#req-01), [REQ-08](REQUIREMENTS.md#req-08) | Governed-operations milestone |
| <a id="g-20"></a>G-20 | **Nothing converges desired state with actual state.** P-7 and [D-14](#d-14) promise that workloads keep running when the governance plane is down, and that only changes to desired state stop. That promise only means something if some block continuously compares what should be running with what is, and acts on the difference — including after the governance plane returns. No block owns that loop, and what a workload must be given at deployment time to survive without it has never been enumerated. [ARCHITECTURE.md §6.4](architecture/ARCHITECTURE-legacy.md#64-when-something-breaks) now states the two properties a workload needs in order to survive the outage — credentials verified locally against a held key, and grants that travel in the caller's credential rather than being looked up per call — which turns this gap from "unenumerated" into "named and unbuilt". For a person the bound on a stale grant is now the credential's lifetime, ten minutes ([D-33](adr/0033-credential-format-and-keys.md)). For a workload's own grants nothing yet delivers them, reconciles afterwards, or defines how long a stale one may be honoured. *Partly closed by [D-81](adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md):* a workload's reading of EHOS's people directory is decided by EHOS at each call, so it is never stale; its grants in other applications' contracts stay open. *Narrowed by [D-55](adr/0055-operator-realises-environments-and-deployments.md) and [D-65](adr/0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md):* the operator keeps what EHOS's objects say running, and the governance plane brings each deployment's record up to date when it returns. What a workload is given at start is enumerated by [D-56](adr/0056-what-a-workload-is-given-at-start.md). What stays open is a workload's grants in other applications' contracts, and an environment's object reconciled with its row at start ([#68](https://github.com/EmpoweredHouse/eh-os/issues/68)). | [REQ-01](REQUIREMENTS.md#req-01), [REQ-11](REQUIREMENTS.md#req-11) | First deployment the team does not watch |
| <a id="g-21"></a>G-21 | **The audit record has no tamper evidence.** [D-39](adr/0039-audit-record-of-platform-decisions.md) keeps the governance plane's own role from changing `audit_events`, but the database's owner, or CloudNativePG's superuser, can still drop the trigger and rewrite rows, and nothing afterwards shows that it happened. A hash chain over the rows, or rows signed with the platform key of [D-33](adr/0033-credential-format-and-keys.md), would. | [REQ-01](REQUIREMENTS.md#req-01) | Before the audit record is offered to an auditor as evidence |
| <a id="g-22"></a>G-22 | **Environments in more than one cluster.** [D-57](adr/0057-several-production-environments-and-resources-apart.md) allows a production environment per region, and a region is usually a cluster of its own. EHOS's operator acts on the cluster it runs in, its resources are reachable only there, and the addresses it gives are that cluster's. Nothing says how an environment in another cluster is realised, reconciled while the governance plane is down, or given its data and its address. | [REQ-11](REQUIREMENTS.md#req-11) | First production environment outside the installation's cluster |
| <a id="g-23"></a>G-23 | **A new pod is unconfined for a moment.** On k3s 1.36.4 its bundled network policy controller, kube-router, programs a pod's rules a moment after the pod starts: measured in Stage 5's step 4, a connection made at once from a new pod in an environment reached the governance plane's pod in another namespace, and every one from two seconds on was refused. So the default-deny rules of [D-55](adr/0055-operator-realises-environments-and-deployments.md) hold for a running pod, not for its first instants, in which a workload's own code, or its migrations, could reach what its environment may not, a data resource bound to another environment included. A network layer that programs a pod before it runs (Calico, Cilium) closes the window; the cluster tests' probe waits five seconds before it tests the rules (`Ehos.ClusterCase.probe/4`, in `test/support/cluster_case.ex`). Measured again on Stage 10's server (k3s 1.36.4, arm64, Oracle Cloud): the window is under about 210 ms there ([evidence](evidence/stage-10.md)). | [REQ-01](REQUIREMENTS.md#req-01), [REQ-11](REQUIREMENTS.md#req-11) | First installation outside the local cluster, or first workload EHOS does not build |

## Sizing

Most of the simplicity in this architecture is justified by the size of the problem: one shared
PostgreSQL, an in-process relay, no archive tier, one modular governance application. If the envelope
is wrong, those choices become shortcuts, so the numbers belong here rather than inside the
reasoning of individual decisions.

| Attribute | Working assumption | Confidence |
| --- | --- | --- |
| Business transaction volume | Back-office scale: thousands of business events a month, hundreds of employees | Stated in [D-03](#d-03) as the basis for having no queryable event history. **Unconfirmed against a pilot** |
| Applications per installation | Tens; thirty to forty is the number the frontend discussion assumed | **Unconfirmed** |
| Processes per application | A product like a CRM is on the order of fifty processes | Stated in [D-22](#d-22). **Unconfirmed** |
| Environments live at once | One production plus a small number of permanent and ephemeral ones | **Unset** |
| Event log growth and retention | The application decides; evidence must outlive the question being asked of it | **Unset** — no number, and it determines whether a single schema holds |
| Conformance evaluation cadence and latency | Unknown: on demand, scheduled, or continuous | **Unset** — and it decides where the engine can live ([G-18](#g-18)) |
| Deployment duration, including a verification round | **Unset** | It bounds how often a team can ship |
| Recovery objectives for the governance plane | Outage degrades to read-only running (P-7); no RTO or RPO agreed | **Unset** — owed before a client production deployment |
| Report freshness a process owner will accept | **Unset** | This is a product question and it constrains the evidence plane |

Each unset row is a question for the first pilot. [Traceability](#traceability) marks the requirement it puts at risk.

## Traceability

Every requirement, where it is addressed, and how confident we are. "Design only" means no
implementation and no proven mechanism anywhere in the prior work.

| Req | Addressed by | Confidence |
| --- | --- | --- |
| [REQ-01](REQUIREMENTS.md#req-01) Secure foundation | [Blocks](architecture/ARCHITECTURE-legacy.md#where-the-pieces-physically-are), [Security model](architecture/ARCHITECTURE-legacy.md#44-where-a-permission-actually-stops-something), [D-07](#d-07), [D-10](#d-10), [D-15](#d-15), [D-40](adr/0040-queries-in-the-contract-with-scope.md) | Partial — [G-1](#g-1), [G-2](#g-2), [G-3](#g-3), [G-9](#g-9), [G-19](#g-19), [G-20](#g-20) open |
| [REQ-02](REQUIREMENTS.md#req-02) Semantic model and development | [Blocks](architecture/ARCHITECTURE-legacy.md#where-the-pieces-physically-are), [ARCHITECTURE.md [State and ownership](architecture/ARCHITECTURE-legacy.md#where-the-state-lives)](architecture/ARCHITECTURE-legacy.md#62-declared-against-observed), [D-01](#d-01), [D-05](#d-05), [D-06](#d-06), [D-11](#d-11), [D-17](#d-17), [D-18](#d-18) | Strong on mechanism — prototype evidence; weak on custody: [G-17](#g-17) and [G-18](#g-18) |
| [REQ-03](REQUIREMENTS.md#req-03) Application cooperation | [Further runtime views](architecture/ARCHITECTURE-legacy.md).2, [D-02](#d-02), [D-03](#d-03), [D-16](#d-16), [D-41](adr/0041-integration-events-publish-consumes-and-inbox.md) | Strong — worked example exists; [G-10](#g-10), [G-16](#g-16) open |
| [REQ-04](REQUIREMENTS.md#req-04) Application consistency | [Further runtime views](architecture/ARCHITECTURE-legacy.md), [Lifecycles](architecture/ARCHITECTURE-legacy.md#the-four-things-with-a-lifecycle), [D-01](#d-01), [D-05](#d-05), [D-13](#d-13), [D-16](#d-16) | Partial — C-1…C-4 mechanical, [C-5](#c-5) unsolved, process-level impact analysis unbuilt |
| [REQ-05](REQUIREMENTS.md#req-05) Reusable models and code | [D-11](#d-11), [D-19](#d-19) | Reframed — reference processes to fork, not configurable subsystems; sequenced last |
| [REQ-06](REQUIREMENTS.md#req-06) Event-driven consistency | [Further runtime views](architecture/ARCHITECTURE-legacy.md).1, [Further runtime views](architecture/ARCHITECTURE-legacy.md).2, [D-03](#d-03), [D-04](#d-04) | Strong — mechanism proven, not at scale |
| [REQ-07](REQUIREMENTS.md#req-07) Policies and compliance | [Company-wide rules and compliance](#company-wide-rules-and-compliance), [D-09](#d-09), [D-10](#d-10), [D-21](#d-21) | Weakest area in the plan, and no longer claimed in the core document — [G-15](#g-15) unbuilt, bet 4 untested. What is demonstrable today is the uncovered list; the rest is an open direction |
| [REQ-08](REQUIREMENTS.md#req-08) Frontend and CLI parity | [Experience](architecture/ARCHITECTURE-legacy.md#where-the-pieces-physically-are), [D-12](#d-12), [D-22](#d-22) | Partial — parity follows from one generated client; the client itself is unbuilt |
| [REQ-09](REQUIREMENTS.md#req-09) Shared platform components | [What must stay replaceable](architecture/cross-cutting/replaceable-seams.md) | Partial — no model or integration gateway, and no seam with a second implementation yet; [G-13](#g-13) open |
| [REQ-10](REQUIREMENTS.md#req-10) Design decisions | [Decisions](#decisions), and per-decision records | Strong |
| [REQ-11](REQUIREMENTS.md#req-11) Environments | [Further runtime views](architecture/ARCHITECTURE-legacy.md), [Lifecycles](architecture/ARCHITECTURE-legacy.md#the-four-things-with-a-lifecycle), [D-08](#d-08), [D-14](#d-14) | Partial — [G-5](#g-5), [G-20](#g-20) open; tenancy removed from the platform |
| [REQ-12](REQUIREMENTS.md#req-12) Developer experience | [D-01](#d-01), [D-11](#d-11) | Partial — generation partly proven; the local development model is **proposed**, and [D-20](#d-20) makes it a delivery requirement rather than a convenience |
| [REQ-13](REQUIREMENTS.md#req-13) Streams and shared views | [D-03](#d-03) | Challenged — no user job in VISION requires stream history; see [ALIGNMENT.md §A-03](ALIGNMENT.md#a-03--where-the-event-log-lives-and-what-it-is-for) |
| [REQ-14](REQUIREMENTS.md#req-14) Console UX | [Experience](architecture/ARCHITECTURE-legacy.md#where-the-pieces-physically-are), [D-12](#d-12), [D-22](#d-22), [D-42](adr/0042-console-design-system-vendored-copy.md) | Weak — [G-8](#g-8); the shared design system is a dependency and does not exist in this repository |

[Sizing](#sizing) has no row in this table and cuts across every one of them. Each unset number there is a risk
to whichever requirement depends on the choice that number would have justified.

---

## Company-wide rules and compliance

**Status: open direction, removed from the core document.** This was a section of
[ARCHITECTURE.md](ARCHITECTURE.md) and was taken out of it, because a core architecture document
should describe what is designed. This is not, and it should not be promised to a client in its
current state.

### What the idea is

Most rules belong to one business process and live in its contract. Some are said to belong to the
company and to no process in particular: a payment above a threshold needs a second approval,
personal data never travels inside a fact, an outgoing customer message is reviewed before it leaves.
The proposal ([D-21](#d-21)) is that a company declares such a rule once, and it attaches to every
contract rather than being restated in each — so that changing the standard is one change rather than
forty, with no way to miss one.

Beside it sits the compliance reading ([D-09](#d-09)): an obligation from a regulation or an audit
is not enforceable as written, and does nothing until it is bound to a control that actually refuses
an action. An administrator binds from a fixed catalogue rather than authoring rules in a policy
language. What comes back is two lists — what is enforced, and what is not.

### Why it was taken out of the core

**Its own motivating examples mostly dissolve.** A payment threshold is a rule of whatever process
pays, and if two processes pay, it goes in two contracts rather than forty. Dropping personal data
from a fact already has a mechanism in [Security model](architecture/ARCHITECTURE-legacy.md#44-where-a-permission-actually-stops-something) and needs nothing new.
Reviewing an outgoing message is a rule of whatever sends messages.

**The mechanism does not exist.** [G-15](#g-15): nothing says whether a company rule is a
declaration, an admission check or a generated addition to each contract, and no prior work covers
it, including the research repository.

**It rests on an untested commercial bet.** [D-09](#d-09) step 2 assumes a certification body will
accept a claim inherited from an environment, and nobody on the team knows whether that is true.

### What survives, and is worth building

One thing, and it needs no new machinery. The platform already has places where something is actually
refused: the capability check at a command entry point, a step only a human may perform, an assertion
with a deadline, a field dropped from a fact, a grant scoped to one environment, admission at
deployment. An obligation either binds to one of those or it does not.

That produces the uncovered list: the obligations nothing enforces. It is demonstrable today, it
needs no `D-21` mechanism, and it is the difference between "we are compliant" and "here is what we
enforce and here is what we do not". If any part of this area is built first, it is that.

## Decisions

[ARCHITECTURE.md](ARCHITECTURE.md) says what the system is. Each entry here says what was committed
to, what it beat, and what it costs, so somebody who disagrees with a piece of the architecture can
find the argument that put it there rather than reopening the question. Numbers never change, which
is why a comment in the code can point at `D-07` and stop ([REQ-10](REQUIREMENTS.md#req-10)).

Seven of them, `D-15` through `D-21`, require the contract language to grow something it does not
have today. They are written as decisions rather than requests because the contract is a proposal
under validation, not a fixed dependency.

| #             | Group       | In one line                                                        |
| ------------- | ----------- | ------------------------------------------------------------------ |
| [D-01](#d-01) | Contract    | Superseded by [D-40](adr/0040-queries-in-the-contract-with-scope.md) (proposed). The contract covers commands and facts, not queries |
| [D-02](#d-02) | Contract    | Four levels; the team boundary is not the deployment boundary      |
| [D-03](#d-03) | Contract    | Two event logs: the application's own, and the platform stream                                       |
| [D-04](#d-04) | Contract    | At-least-once delivery; idempotency is a contract property         |
| [D-05](#d-05) | Evidence    | Declared versus observed is the product                            |
| [D-06](#d-06) | Evidence    | Four verification moments, each a different question               |
| [D-07](#d-07) | Governance  | Five principal types, one authorization path                       |
| [D-08](#d-08) | Governance  | One installation per company; no tenants                           |
| [D-09](#d-09) | Governance  | A certified environment, and we never certify ourselves            |
| [D-10](#d-10) | Governance  | Requested versus granted permissions                               |
| [D-11](#d-11) | Building    | Layered generation; generated and hand-written code kept apart     |
| [D-12](#d-12) | Building    | One generated client; CLI, MCP and frontend consume it             |
| [D-13](#d-13) | Evidence    | No answer is never reported as a negative answer                   |
| [D-14](#d-14) | Building    | EHOS built by using it; the data plane survives the control plane  |
| [D-15](#d-15) | Contract    | The command is a declaration; the capability derives from it       |
| [D-16](#d-16) | Composition | Two-stage verification, in an ephemeral environment                |
| [D-17](#d-17) | Evidence    | The contract is the approved artifact; every other view renders it |
| [D-18](#d-18) | Governance  | A process names an owner; who enforces a rule is derived           |
| [D-19](#d-19) | Contract    | Three kinds of workload; only one needs a contract                 |
| [D-20](#d-20) | Building    | Two editions; the line is cross-application consistency            |
| [D-21](#d-21) | Governance  | Organization rules that every contract inherits                    |
| [D-22](#d-22) | Building    | A frontend is a declared workload; its unit is the product         |
| [D-23](#d-23) | Building    | Kubernetes runs the workloads; EHOS is an operator on it           |
| [D-24](adr/0024-identity-issued-by-ehos.md) | Governance | EHOS signs people in and issues the credentials applications verify locally |
| [D-25](adr/0025-one-repository-for-specification-and-code.md) | Building | Specification and code in one repository |
| [D-26](adr/0026-one-image-two-roles.md) | Building | Governance plane and operator: one image, two roles |
| [D-27](adr/0027-local-toolchain-and-cluster.md) | Building | asdf for tool versions, k3d locally, Mix as the only entry point |
| [D-28](adr/0028-cluster-api.md) | Building | EHOS's cluster objects: group, kinds, placement, who writes what |
| [D-29](adr/0029-distribution-chart.md) | Building | Superseded by D-30. The distribution chart: CRDs as templates, CloudNativePG as a prerequisite, migrations in an init container |
| [D-30](adr/0030-distribution-chart-waits-and-encrypts.md) | Building | Supersedes D-29: the same chart, migrations that wait for the database, and TLS unless turned off |
| [D-31](adr/0031-roles-and-the-union-credential.md) | Governance | Roles bound to principals; a credential carries the union. Partly supersedes D-24 |
| [D-32](adr/0032-application-manifest.md) | Governance | The application manifest: capabilities and roles generated from the contracts, one version in force per environment |
| [D-33](adr/0033-credential-format-and-keys.md) | Governance | Ten-minute Ed25519 JWTs carrying their capabilities; keys in a chart-made Secret |
| [D-34](adr/0034-verifier-in-ehos-contract.md) | Governance | `eh_os_contract_auth`: local verification, command authorization, keys kept in the application's database |
| [D-35](adr/0035-people-join-by-invitation.md) | Governance | Invitation only; the generated registration page is removed |
| [D-36](adr/0036-mail-over-verified-smtp.md) | Building | Mail over SMTP with verified TLS; without SMTP the console says it sends none |
| [D-37](adr/0037-principals-share-one-key.md) | Building | Every principal is a row in `principals` whose key its person or agent shares; the release invitation makes the first administrator |
| [D-38](adr/0038-manifest-schema-and-digest.md) | Building | The application manifest is strict JSON; its digest is the SHA-256 of its RFC 8785 form with its lists of declarations sorted |
| [D-39](adr/0039-audit-record-of-platform-decisions.md) | Governance | Every platform decision, refusals included, is a row in an append-only `audit_events` table; migrations run as the database's owner, and the governance plane as a role that may only insert into it and read it |
| [D-40](adr/0040-queries-in-the-contract-with-scope.md) | Contract | Proposed. Supersedes D-01: a query is declared and grants a capability; a role binding narrows it to the values of one scope field, carried per capability in the credential |
| [D-41](adr/0041-integration-events-publish-consumes-and-inbox.md) | Composition | Proposed. An event leaves only through `publish`; the manifest registers `publishes` and `consumes`, C-3 and C-4 refuse at activation, the transport adapter enforces subscription grants, the domain log is the outbox |
| [D-42](adr/0042-console-design-system-vendored-copy.md) | Building | The console is styled from a vendored copy of the EmpoweredHouse design system, refreshed from Claude Design on request, one way; fonts served by the console; the marks left to the founders |
| [D-43](adr/0043-verifier-as-built-authorizes-in-the-engine.md) | Contract | Amends D-34 as built: the engine asks an `Authorizer` before dispatch, the test helper is keyed by capability, an allowed command leaves two rows, and an application's name in EHOS is its domain's `name:` |
| [D-44](adr/0044-issuer-publishes-credential-metadata.md) | Governance | EHOS serves `ehos.issuer/v1` at `/.well-known/ehos-issuer` with `jwks_uri` and the longest credential lifetime; applications bound `exp` by it, and a lifetime change is choreographed like a rotation |
| [D-45](adr/0045-local-cluster-serves-ehos-over-tls.md) | Building | k3d serves EHOS at `https://ehos.localhost` on port 443, certified by cert-manager from a CA of the cluster's own; a CoreDNS rewrite gives pods the same name; the chart gains `governance.ingress.tls.secretName` |
| [D-46](adr/0046-audit-records-own-account-links-and-api-refusals.md) | Governance | Amends D-39: a person's own email and password changes, sign-in links asked for and refused, a disabled person's API call (`disabled`, not `unknown_principal`) and a refused review of an activation are recorded; no address a person has not been given is kept, and text a caller sent that names nothing is kept cut to 64 code points |
| [D-47](adr/0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md) | Governance | Extends D-31 and D-36: without mail, a re-invitation's link goes only to an inviter who could have bound each of the invitee's bindings; an agent holds a capability only where its owner does, when asked; every bind and unbind takes one advisory lock |
| [D-48](adr/0048-manifest-names-are-at-most-63-characters.md) | Building | Amends D-38: a command, a role's name after `<application>.` and a principal kind are at most 63 characters, as the application's name is, so every role v1 accepts fits `role_bindings.role` and can be bound |
| [D-49](adr/0049-unstorable-text-is-refused-where-a-request-enters.md) | Governance | Serves FM-21 and D-39: a NUL, or bytes that are not UTF-8, in any parameter or path segment is refused by `EhosWeb.StorableText` before anything decides, as a plug in the endpoint (400) and as the first `on_mount` hook of every `live_session` (mounts, patches and events); such a request is not a decision and is not recorded; a manifest, read as bytes, is refused where it is decoded, and recorded |
| [D-50](adr/0050-a-submission-is-refused-before-its-document-is-read.md) | Governance | Amends D-39: a manifest submission from a caller who holds `ehos.application.register` neither at the whole platform nor at an application is refused `forbidden` before the document is read, and its row keeps nothing from it |
| [D-51](adr/0051-ehos-yaml-is-defined-by-ehos.md) | Building | `ehos.yaml` has one definition, the JSON Schema `ehos.yaml/v1` EHOS publishes; v1 holds `needs.database`, `serves` and `health`; the console has a checking page and checks the manifest before a deployment is confirmed |
| [D-52](adr/0052-one-manifest-generated-at-deploy-offers-and-needs.md) | Governance | Amends D-32 and D-38: `ehos.manifest/v2` is `ehos.yaml` extended with `application`, `contracts` and `offers` by `eh-os-contract`; an authority digest over `offers` keys the version D-32 activates; a deployment records the image digest and the manifest digest |
| [D-53](adr/0053-stage-5-deploys-to-production-without-a-trial.md) | Building | Superseded by D-105. A deviation from D-16 until Stage 8: production is deployed to directly by digest, with the lifecycle `pending → activating → active`, `failed` and `superseded` |
| [D-54](adr/0054-resources-bindings-and-a-schema-with-two-roles.md) | Building | A register of resources in the console; a default binding per environment and an override per application × environment; per binding a schema `<application>_<environment>` with an owner role that migrates and a runtime role for DML; a need with no binding is refused (FM-28); amended by D-63: the schema is `ehos_<application>_<environment>` |
| [D-55](adr/0055-operator-realises-environments-and-deployments.md) | Building | Extends D-26 and D-28: a namespace `ehos-env-<name>` with a quota, Pod Security `restricted` and default-deny network rules; a `Deployment` by digest, a `Service`, an `Ingress` for public ports; status back through the object; the operator's `ClusterRole` confined by a `ValidatingAdmissionPolicy`; not a proxy (P-7) |
| [D-56](adr/0056-what-a-workload-is-given-at-start.md) | Building | Part of G-20: the environment variables and mounted files every workload receives (`EHOS_ISSUER`, `EHOS_AUDIENCE`, `EHOS_CA_FILE`, `DATABASE_URL`, `DATABASE_SCHEMA`, …), none of which needs the governance plane afterwards |
| [D-57](adr/0057-several-production-environments-and-resources-apart.md) | Governance | Amends D-08: several production environments (one per region) in one installation; a data resource serves production or non-production, never both, refused at binding; environments in other clusters are G-22 |
| [D-58](adr/0058-a-removed-environment-keeps-its-row-and-frees-its-name.md) | Governance | Refines D-55: a removed environment keeps its row, which the audit record references; removal is refused while a binding, a version in force or a deployment names it; the name is free again once the cluster has removed the `EhosEnvironment` |
| [D-59](adr/0059-cert-manager-issues-and-trust-manager-copies-the-data-ca.md) | Building | cert-manager, a prerequisite of every installation, issues each data resource's server certificate from a CA kept in its own namespace; trust-manager copies that CA's certificate, and EHOS's CA from a chart value, into a ConfigMap in every environment's namespace; trust-manager reads no Secret in `ehos-data`, and the CA's key stays until a person rotates it |
| [D-60](adr/0060-ehos-database-apart-and-confined.md) | Building | The governance database is never a data resource, runs apart in `ehos-system`, and a NetworkPolicy on its pods admits only the governance plane, its own instances and CloudNativePG's operator, whatever the connecting pod's own rules |
| [D-61](adr/0061-no-channel-binding-until-postgrex-has-it.md) | Building | Amends D-59: Postgrex has no channel binding, so a workload connects with a password over TLS, `verify-full`; a holder of the data CA's key on the network path could relay a login, an accepted risk until Postgrex offers SCRAM-SHA-256-PLUS |
| [D-62](adr/0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md) | Building | Clarifies D-45 for applications' addresses: on the local cluster the CA moves behind one `ClusterIssuer` in cert-manager's namespace, which an admission policy confines to `ehos-system` for the console and to each environment's namespace for its own names; every `Ingress` gets a certificate of its own through cert-manager's ingress-shim, and CoreDNS gives pods every name under `ehos.localhost` |
| [D-63](adr/0063-schema-names-carry-ehos-and-fit-when-chosen.md) | Building | Amends D-54: a schema is `ehos_<application>_<environment>`, which the `EhosDeployment` definition and the operator check exactly; an environment is refused when an existing database application's schema would not fit in it, and an application's first database binding when its schema would not fit in an existing environment |
| [D-64](adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md) | Governance | Amends D-24, D-33 and D-56: EHOS is an OpenID Connect provider for the workloads it deploys that serve pages, one confidential client per workload × environment proving itself with `private_key_jwt`, with a derived redirect URI; authorization code with PKCE; the access token is the D-33 credential, one audience, one per application the pages call, named by its address as an RFC 8707 `resource`; an application other than the client's own only when `ehos.yaml` declares it and the application's side agrees; renewed by a rotated refresh token decided again from the bindings in force; attesto behind a gate, Hydra if it fails; oidcc in `eh_os_contract_auth`; end users who are not EHOS people stay G-3; D-44's `ehos-issuer` stays beside `openid-configuration` |
| [D-65](adr/0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md) | Building | Clarifies D-55 for status and undoing: the operator reports `image`, `Available` and `Progressing` for the deployment the spec names, keeps the last available spec in status and applies it again, its whole workload, when a rollout stalls (a first deployment is scaled to zero); one poller per governance node lists the `EhosDeployment` objects every 5 s, moves rows to `active` (earlier ones `superseded`) or `failed` with conditional updates, writes again a `pending` deployment whose writer died and an object a late write overwrote, from the spec kept on the row; moves go into the row, not the audit record |
| [D-66](adr/0066-pkce-stays-required-and-the-conformance-gate-runs-the-basic-modules-with-private-key-jwt.md) | Governance | Amends D-64 after the Stage 9 spike: PKCE stays required of every client, and only a `MIX_ENV=conformance` build, read at compile time, lets the suite's two clients omit it; gate 3 runs the suite's `oidcc-test-plan` with `private_key_jwt` and the Config OP plan, with named expected failures (RS256, key rotation by hand, three warnings); no Basic OP certification claimed; ID tokens `Ed25519` without `at_hash`; attesto's core without `attesto_phoenix`; a credential's refusal decided before the transaction that issues it; the limits 12 hours absolute and 1 hour idle; `sign_in.applications` in `ehos.yaml/v2` |
| [D-67](adr/0067-a-deployment-fails-and-its-object-is-left-alone-by-the-operator-s-stall-marker.md) | Building | Clarifies D-65 for two of the poller's moves: an `activating` deployment fails when `Progressing` is `False` and the operator recorded the object's generation stalled (`status.stalled == metadata.generation`), not on `Progressing` alone; an object carrying another deployment's spec is written again with the one in force unless its generation is recorded stalled, which the operator handles |
| [D-68](adr/0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md) | Governance | Amends D-56 and fixes three details D-64 leaves open, for Stage 9's steps 2, 3 and 6: the client key file is a private Ed25519 JWK with `use`, `alg` and an RFC 7638 thumbprint `kid`, the status holds it without `d`; `post_logout_redirect_uri` is exactly `https://<host>/`; an application's one `resource` address is `https://<application>.<environment>.<installation domain>`, and a workload that serves pages is given `EHOS_SIGN_IN_APPLICATIONS`, a JSON object from each declared name to it |
| [D-69](adr/0069-an-application-signs-people-in-only-when-its-ehos-yaml-declares-sign-in.md) | Governance | Amends D-64, D-66 and D-68: a client of sign-in is an application whose `ehos.yaml/v2` declares the top-level `sign_in` mapping (`{}` for its own application only, `applications` for others), refused without a public entry `web`; `ehos.yaml/v1` signs nobody in; the governance plane writes `spec.signIn` and the operator keys the client key on it, not on a public `web` |
| [D-70](adr/0070-an-application-s-side-agrees-to-another-s-pages-on-its-environment-tab-and-the-agreement-lasts-until-withdrawn.md) | Governance | Fixes what D-64 leaves open of the agreement: a deployment naming another application in `sign_in.applications` is decided as any other, and only the credentials for that application wait; someone holding `ehos.application.deploy` for it there agrees on its environment tab, only to a request a deployment in force makes; the agreement holds across the client's deployments until withdrawn, and grants only while the client names the application; each agreement and withdrawal is a recorded decision |
| [D-71](adr/0071-nonce-stays-required-and-the-conformance-gate-expects-the-request-without-nonce-to-fail.md) | Governance | Amends D-66: `nonce` stays required of every authorization request (D-64), and the conformance gate's list of expected failures names `oidcc-ensure-request-without-nonce-succeeds`, refused with `invalid_request`; the job also fails when a listed failure does not happen |
| [D-72](adr/0072-the-design-system-is-a-library-ehos-design-kept-in-ehos-tools.md) | Building | Supersedes D-42: the design system becomes the Mix package `ehos_design` in ehos-tools (`packages/ehos_design`), taken as a Git dependency with `sparse:` and a tag; tokens and fonts as one layer, the Tailwind and daisyUI mapping as another; the `sync-design-system` skill moves with it; generated applications import it as a replaceable default; the console and `eh_os_contract_web` (build-time only) switch from their copies; licence open, marks not copied |
| [D-73](adr/0073-a-capability-names-a-command-a-query-or-a-recording.md) | Governance | Extends D-31 and D-32, takes the unscoped part of D-40: a capability in `ehos.manifest/v2` carries exactly one of `command`, `query` and `record`, its name repeating it; v1 unchanged; the canonical form writes only the one present, so existing digests stand; roles may hold all three; scope stays D-40's |
| [D-74](adr/0074-ci-runs-the-cluster-job-once-per-ready-pull-request-that-changes-code.md) | Building | Takes up D-25's note: a `Changes` job lists a pull request's files; prose alone (`docs/` but the two pages tests read, root Markdown, `.claude/`, `.github`'s own files) skips Check, Conformance, Image and Cluster; Cluster runs only on ready pull requests and by hand (`workflow_dispatch`), never on a push to `main`; a failed filter skips nothing |
| [D-75](adr/0075-a-label-is-at-most-256-characters-and-holds-no-control-or-format-character.md) | Governance | Bounds D-32 and D-73: a capability's or role's `label`, in v1 and v2, is at most 256 characters (graphemes) with no Unicode Cc or Cf character; stored versions keep their digests, only documents submitted again are checked |
| [D-76](adr/0076-the-authority-form-leaves-out-a-capability-s-process-and-the-manifest-s-contracts.md) | Governance | Amends D-52: the authority digest no longer covers a capability's `process` or the top-level `contracts`, which grant nothing and which no review shows; both stay in the manifest digest, the schema is unchanged, and stored versions' authority digests are recomputed |
| [D-77](adr/0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md) | Building | Layer 0 of an installation: the server and its network in OpenTofu, one root module per provider under `deploy/tofu/`, first Oracle Cloud; k3s installed by cloud-init; `mix ehos.server` runs it; port 6443 never public; state encrypted on the workstation |
| [D-78](adr/0078-the-ehos-image-is-published-for-amd64-and-arm64-under-one-digest-built-natively-on-each.md) | Building | The EHOS image built, started and scanned natively on amd64 and arm64 runners and published as one OCI index, whose digest is what EHOS records |
| [D-79](adr/0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md) | Building | `Ehos.Dev.Cluster` split into creating k3d and installing into a kubeconfig context; `mix ehos.install` installs a published digest into a server through an SSH tunnel; the installation's own CA and an `sslip.io` name for Stage 10 |
| [D-80](adr/0080-ehos-s-api-lists-people-to-ehos-people-read-and-manages-them-for-ehos-people-manage.md) | Governance | Extends D-31 and D-35, amends D-64 and D-66 (scopes beyond `openid`), answers the part of #100 it needs (whoever signs in to any application is a person): a person has an optional `name`; `ehos.people.read` at the platform scope, in `ehos.administrator` and a new role `ehos.people_reader`, implied by `ehos.people.manage`; `/api/people` lists and reads people for either, and invites, renames, disables and enables them for a manager; no `DELETE`, and a manager never changes someone else's email; sign-in offers `email` and `profile` |
| [D-81](adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md) | Governance | Extends D-31, D-37 and D-69, follows D-70, deviates from P-7 and D-14 for one read, decides a workload's grant from EHOS per call (part of G-20): `ehos.yaml/v3` adds `needs.people: read`; a holder of `ehos.people.manage` agrees on the environment tab until withdrawn; the workload is a principal of kind `workload` that takes a ten-minute `ehos` credential with no capabilities through `client_credentials` and `private_key_jwt`, can be bound no role, and reaches only `GET /api/people`; no copy of the directory, so a page that lists people fails while EHOS is down |
| [D-82](adr/0082-only-the-people-who-deploy-and-run-the-platform-see-its-environments-and-resources.md) | Governance | With D-80's people, every person sees only My roles (with a link to each application environment they hold a role in), Credentials, the `ehos.yaml` check, My activity (audit rows of them and their agents) and settings; Environments and Resources need one of the platform capabilities (register, deploy, release approve, environment manage, resource manage) at any scope; an application's own roles open nothing else |
| [D-83](adr/0083-a-server-on-aws-is-an-ec2-graviton-instance-and-on-gcp-a-compute-engine-instance-each-made-by-its-own-module.md) | Building | A server on AWS is an EC2 `t4g.large` with an Elastic IP in its own VPC, on GCP an `e2-standard-2` with a static address in its own network, each made by its own OpenTofu module with the shared cloud-init; `mix ehos.server up --provider` keeps the provider with the installation. |
| [D-84](adr/0084-up-takes-the-server-s-size-in-the-provider-s-own-terms-keeps-it-and-resizes-a-server-in-place.md) | Building | Extends D-83: `up` takes `--ocpus` and `--memory-gb` on Oracle and `--instance-type` on AWS and GCP, and keeps what is given in the installation's variables; another size is an in-place update that restarts the server, and one whose plan replaces it is still refused without `--replace`. |
| [D-85](adr/0085-a-ci-job-started-by-hand-makes-a-server-from-nothing-with-the-cloud-s-credentials-in-a-protected-environment-and-always-removes-it.md) | Building | The Server check workflow, started by hand only, runs `mix ehos.server.check`: a server from nothing, EHOS, ehos-ledger through the console's functions and Stage 10's checks, timed; `down` always after. The cloud's secrets are in the `server-check` environment and reach two steps; Oracle's is an API key, AWS and GCP will federate with OIDC. |
| [D-86](adr/0086-the-design-system-s-source-holds-component-stylesheets-and-ehos-design-ships-the-components-built-on-them.md) | Building | Amends D-72: a component's look is a stylesheet in the design system's source (`components/<name>.css`, first the listbox), copied into `ehos_design` byte for byte with its hash in `SOURCE.md`; `ehos_design` ships `picker/1` and `combobox/1` with one colocated hook (arrow keys, Home/End, Enter, Escape, `aria-activedescendant`), LiveView required (clarified on 8 October 2026); an agent writes to the source only at a maintainer's request, for named files; LiveSelect rejected for its missing ARIA |
| [D-87](adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md) | Building | `ehosctl` carries two planes and each command belongs to one: governed (`login`, `roles`, `apps`, `call`, `credential`, `people`, `deploy`, `installation`, every action of the console, later `db connect` and `tunnel`), acting only as the signed-in person through EHOS's API; platform (`server`, `install`, `doctor`), acting with cloud, SSH or kubeconfig access and never reaching an application's data. The operator's Mix tasks (`ehos.server`, `ehos.install`) and the local bootstrap tasks are removed once `ehosctl` and the API cover them; the tasks for building EHOS stay; the installation code is moved, not copied |
| [D-88](adr/0088-a-sign-in-s-granted-set-is-the-client-s-own-application-and-every-application-its-side-agreed-to.md) | Governance | Amends D-64 and D-70, found by Stage 9's closing test (#198): a sign-in's granted set is the client's own application and every application in its `resources` (declared and agreed), whether or not the authorization request names them as `resource`; a named one outside `resources` is still refused `invalid_target`; signing in still needs a role in the client's own application or one the request names |
| [D-89](adr/0089-ehosctl-signs-a-person-in-as-a-public-client-through-a-loopback-redirect-and-gets-each-credential-by-renewal.md) | Governance | `ehosctl` is one public client, `ehosctl`, of D-64's provider: authorization code with PKCE through `http://127.0.0.1:<any port>/callback` (RFC 8252), any person not disabled may sign in, and each credential, for EHOS's API or any application × environment where a role is bound, is a renewal naming its `resource`, decided and recorded as the Credentials page's. For this client, D-66's limits become a fresh password at `login`, seven days absolute and three idle, apart from the browser's session; the token is kept in the system keychain, else a file only the person reads; a terminal's sign-in ends by `ehosctl logout` (RFC 7009) or from the console's list of signed-in terminals. No device flow, no personal access tokens |
| [D-90](adr/0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md) | Governance | For `ehosctl installation` and its page, the governance plane's service account gains one `ClusterRole`, `ehos-governance-usage`: `list` on nodes, on resourcequotas and on `metrics.k8s.io` nodes and pods, nothing else; its writes stay EHOS objects in `ehos-system`. The code lists only what the operator labelled; without metrics-server the usage is shown as unavailable and capacity and quotas are shown. Amends D-26 and D-55's "touches no infrastructure" to "writes only EHOS objects". Options rejected: the operator collecting into EHOS objects (stale, much more code), per-namespace bindings (kept for a cluster that runs more than EHOS), a metrics stack |
| [D-91](adr/0091-every-component-releases-the-same-way-and-says-which-interfaces-it-produces-and-accepts.md) | Building | Five named, versioned interfaces (`ehos.api`, `ehos.yaml`, `ehos.manifest`, `ehos.credential`, `eh_os_contract.api`); every release of eh-os, ehos-tools and eh-os-contract says in `release.json` (`ehos.release/v1`) which it produces and accepts and what it requires, and EHOS's `GET /api/v1` says the same from the running code, with its routes read from the router and the oldest `ehosctl` it accepts. The API moves to `/api/v1`, old paths answering through 0.5. Versions are `X.Y.Z-dev` between releases and a build names its commit. One release job per repository: tag = `mix.exs` version, notes = the package's Keep a Changelog section via parse-changelog, published with `gh`; `ehosctl` keeps `v…` tags and alone in ehos-tools is marked latest (mise). Changelogs stay hand-written, one rule and format in three repositories, checked in CI. `ehosctl` takes what is accepted from the installation and what is newer from GitHub's releases. eh-os-contract releases 0.3.0 under one tag, each package at its own version (amended before merge, so `eh_os_contract_auth` stays 0.1.x), and T-05 is superseded. Options rejected: version ranges only, an API level raised by hand, a reusable workflow in ehos-tools, release-please, EHOS reading GitHub |
| [D-92](adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md) | Building | The installation code (`Ehos.Dev.Server`, `Provider`, `Install`) moves into a package in ehos-tools that `ehosctl` compiles in and eh-os depends on as it does `ehos_design`, so `mix ehos.cluster` and the Cluster job keep testing it. EHOS's release pushes the chart to GHCR by digest and attaches the OpenTofu modules with their SHA-256; `release.json` gains `chart`, `modules` and `migrates`. `ehosctl install`/`upgrade` resolve a version through it, run OpenTofu, Helm and kubectl pinned through mise, and read the running version from the Helm release. Options rejected: a package in eh-os, the code only in `ehosctl`, the chart embedded in `ehosctl` |
| [D-93](adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md) | Governance | The OpenTelemetry Collector as a DaemonSet in `ehos-system` collects every EHOS workload's standard output and OTLP traces, attributing each to its application, environment and deployment from the pod, overwriting what the workload sent; a store in the installation, chosen by a spike against stated gates, keeps each application × environment's logs as its own tenant for seven days unless set, and traces only if the chosen store holds them (otherwise they go to a bound destination or are dropped), and an external OTLP destination may be bound as well or instead; reading is `ehos.telemetry.read` at a platform role's scopes, through one function behind the console, `/api/v1` and `ehosctl logs` (`--deployment`, `--since`, `--grep`, `--follow`, `--platform`), with refusals and reads recorded; live logs from `pods/log` first was turned down as a half-measure |
| [D-94](adr/0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md) | Governance | Amends D-93 after Stage 15's spike (#425): neither VictoriaLogs nor Loki takes a tenant from a log's attribute, so VictoriaLogs keeps the logs with the applications in tenant `1` and EHOS in tenant `2`, `ehos.application` and `ehos.environment` as stream fields set by the collector from the pod, and every query from `Ehos.Telemetry` narrowed by `extra_stream_filters`, which the store applies to every subquery; Basic Auth, a network rule, retention and a soft disk limit with a fifth of the disk kept free; a compromised collector could read both tenants, accepted while an installation has one node, with vmauth before more; Loki lost on per-tenant collector configuration, memory and AGPL-3.0 |
| [D-95](adr/0095-the-server-check-installs-a-release-of-ehos-with-the-released-ehosctl-not-a-commit-s-build.md) | Building | Amends D-85 (#429): the server check runs the released `ehosctl` eh-os pins, checked by its SHA-256, against a released EHOS by version, as an operator does: `mix ehos.server.check --version V [--upgrade-to W]` makes the server, installs, runs Stage 10's checks, upgrades and is refused the way back; a commit is checked on k3d by the Cluster job alone; commits' charts published for a hidden `ehosctl` option, and a hybrid with two install paths, lost |
| [D-96](adr/0096-the-log-collector-keeps-its-read-offsets-in-a-directory-on-the-node-handed-to-it-by-a-step-that-may-only-chown.md) | Governance | Amends D-93 (#430): the collector keeps `file_log`'s offsets with `file_storage` in a writable `hostPath`, `/var/lib/ehos/<release>-telemetry-collector`, which an init step running busybox by digest as uid 0 with `CAP_CHOWN` alone hands to uid 10001; files it knows are read from where it stopped, others from their start, rotated ones too; the cost is root in one step, a directory a compromised collector could fill, and one full re-read when offsets are missing |
| [D-97](adr/0097-the-api-follows-logs-as-server-sent-events-each-tail-checked-again-every-fifteen-seconds-and-ended-after-an-hour.md) | Governance | Amends D-93 (#464): `/api/v1` follows logs as server-sent events (`event: line` with the line's time as its id, a heartbeat every 15 s, `event: end` saying why); the binding is checked again with each heartbeat, so a removed one ends the tail within 15 s (FM-20); a tail lasts an hour, a principal holds three; one `telemetry.read` per tail; the cost is a held connection per tail on the governance plane |
| [D-98](adr/0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md) | Governance | #468: an ephemeral environment names its application and is created, extended and removed by whoever holds `ehos.application.deploy` on it, from a template the installation keeps (default bindings, never production's, and a seed profile); 24 hours unless asked, 7 days at most from an extension; 3 per application and 6 per installation, with an ephemeral quota from the chart that a template may lower or raise up to the chart's ceiling; expiry found by a pass every minute, not an Oban job; `needs.database.seed` in `ehos.yaml/v4` runs after migrations in ephemeral environments only; the governance plane withdraws, unbinds and removes it on expiry as `environment.expire`; production is kept apart by credentials bound to `<app>/<env>`, the ingress path named and accepted; a capability of its own, removal by the operator, a seed through the contract and a second ingress controller lost |
| [D-99](adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md) | Governance | Accepted (#469): OpenBao 2.7 by digest in the chart, one Raft node on a kept volume, a static seal key the chart keeps, configured by its own self-initialisation with no root token left; the governance plane's service account may only write values, the operator's only read them, an admin role for backups reachable only through the cluster; a deployment carries references, and the operator writes the resolved versions into a Secret in the environment's namespace; the cost is a seal that protects backups and not the server, and a governance plane that may now overwrite a value it cannot read |
| [D-100](adr/0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md) | Governance | #468, amends D-98 and D-54: removing or expiring an ephemeral environment is one decision that marks its deployments `withdrawn` (a new final state), deletes its versions in force, role and resource bindings and agreements, keeps deployments, workloads and the record, and deletes its `EhosDeployment`s and `EhosEnvironment`; an ephemeral deployment's spec carries `data.reclaim: delete`, on which the operator's finalizer drops the schema with a Job as its owner, deletes both roles and their Secrets, and refuses it for a production environment; a name comes back only once every object of it is gone; removing any environment asks for its name (`confirm`), and a production one needs `ehos.environment.remove_production`, the administrator's alone; keeping the data and refusing the name, or keeping it for days, lost |
| [D-101](adr/0101-a-teardown-deletes-cluster-objects-after-it-commits-keeps-a-schema-s-name-until-its-data-is-gone-and-the-operator-drops-only-what-is-plainly-ephemeral.md) | Governance | Accepted (#468), amends D-100: the teardown's transaction touches only rows and keeps the resource bindings, which reserve the schemas' names; the `EhosDeployment`s are deleted after it commits, and `settle_teardowns/2` in each poller pass deletes those left and releases the bindings once no object names their schema. The operator drops data only in an `EhosEnvironment` that says `ephemeral`, never a schema another live deployment names, removes the entry before the reclaim Job, skips the Job once the roles are gone, and waits for each role; a role may be made dropped only if it was made labelled `ehos.empowered.house/reclaim: delete`, a label that never changes |
| [D-102](adr/0102-an-application-s-logs-are-read-through-a-role-of-their-own-bound-per-application-and-the-platform-operator-reads-only-ehos-s-own.md) | Governance | Accepted (#489), amends D-93: `ehos.telemetry.read` reads an application's logs only, held by `ehos.administrator`, `ehos.application_administrator` and a new role `ehos.log_reader` bound per application or application × environment; `ehos.platform_operator` no longer holds it and reads EHOS's own logs with `ehos.platform_telemetry.read`, which reads no application's; the capability's description says what reading an application's logs reveals |
| [D-103](adr/0103-an-application-s-secrets-are-managed-through-a-capability-of-their-own-held-by-its-administrators-and-a-secret-in-use-is-not-deleted.md) | Governance | Accepted (#503): `ehos.secret.manage` sets, rotates and deletes an application's secrets, never reads one; held by `ehos.administrator` and `ehos.application_administrator`, not by `ehos.platform_operator` nor by `ehos.application.deploy`'s holders (step 5's CI identity); a template's default is set at the application; names and versions are listed to holders of it or of `ehos.application.deploy`; a secret a deployment resolves to is refused deletion (`in_use`); a value travels only in a request's body |
| [D-104](adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md) | Governance | Accepted (#508), amends D-99: no interface of EHOS returns a secret's value, and the governance plane's own role cannot read OpenBao, but a compromised governance plane reaches values by deploying a workload that is given them, as it reaches a workload's database; D-99's driver 4, its first consequence and its consequence about a compromised console say so, and that EHOS's own record does not show what a compromised governance plane did; giving secrets only to signed images is left to a later record (#513) |
| [D-105](adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md) | Governance | Accepted (#515), supersedes D-53, amended by D-108: a deployment to a production environment is refused (`promotion_required`), the first one included; a candidate is a deployment `active` in an ephemeral environment of its application; a promotion is a record of its own, `requested → approved \| refused \| withdrawn`, requested by a holder of `ehos.application.deploy` in that production environment, binding the candidate's image, manifest and authority digests and the version in force; approving decides production's deployment again for production (names, bindings, authority, production's own secrets) and needs `ehos.release.approve`, plus `ehos.application.register` when authority expands; a role `ehos.process_owner` holds it, `ehos.application_administrator` does not; four eyes excludes the candidate's deployer and the requester unless the chart's `governance.promotion.fourEyes` is `false`, and every self-approval is recorded; one approval per production environment (D-57); the deployment gets no new states; the trial, not a verification, and C-3/C-4 stay interim |
| [D-106](adr/0106-the-architecture-is-described-in-three-levels-as-its-parts-and-their-maturity-and-everything-else-is-linked.md) | Building | Accepted (#519): the architecture is three levels after C4 (a top page, an area page, a concept page), bounded by Diátaxis; it holds the parts, boundaries, connections, mechanisms and properties, and each part's maturity as a badge (Built, Building, Decided, Planned, Idea, Open) instead of stage prose; reference, how-to, reasons and status keep their own homes and are linked; the glossary is normative and the ecosystem is described from eh-os |
| [D-107](adr/0107-architecture-diagrams-are-svg-files-generated-by-mix-from-hand-laid-sources-and-skinned-by-ehos-design.md) | Building | Accepted (#519): architecture diagrams are hand-laid SVG sources, plain data never evaluated, that `mix ehos.gen.diagrams` writes into `docs/architecture/img/<id>.svg`, skinned from `ehos_design`'s tokens in both themes with the faces they use embedded; by the diagram-design method within nine parts and twelve connectors, in twelve types; checked by the task and in ExUnit; amends D-74 so that `docs/architecture/**` and `docs/adr/**` start the Check job alone; no Mermaid |
| [D-108](adr/0108-the-chart-installs-a-second-postgresql-instance-trial-for-non-production-environments-so-a-candidate-has-a-database-to-run-on.md) | Building | Accepted (#515), amends D-105: the chart's `dataResources.postgres` lists a second instance, `trial` (requests 50m and 128 Mi, limit 256 Mi), which the installer classifies to serve non-production environments and binds to the template ephemeral environments are made from, so a candidate with a database runs and the first promotion is possible; classification stays a person's (D-57); the local cluster, CI and `mix ehos.server.check` promote `ehos-ledger` through a candidate on it |
| [D-109](adr/0109-the-person-who-runs-an-installation-is-its-installation-administrator-and-operator-names-only-ehos-s-role.md) | Governance | Accepted (#528): "operator" names only EHOS's role; the person who makes an installation's server and installs and upgrades EHOS is its installation administrator; D-79 and D-87 are read with that word, their decisions unchanged |
| [D-110](adr/0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md) | Governance | Accepted (#530), amended by D-114, amends D-39 for refusals that match no trust: a pipeline deploys as its application's deployment identity, a principal of its own kind made with a trust that names a GitHub repository by its immutable ids, the refs it accepts and optionally its GitHub environments, protected refs and workflow; GitHub Actions' OIDC token, verified against GitHub's keys, used once and only for `pull_request`, `push` and `workflow_dispatch`, is exchanged at `/oauth/token` (RFC 8693) for a ten-minute `ehos` credential, admitted only on the routes that create, extend, remove, preview, deploy to and read that application's ephemeral environments and allowed there by `Ehos.Authority` alone, on behalf of the person linked to the GitHub account that started the run, so four eyes excludes them |
| [D-111](adr/0111-the-ehos-yaml-schema-is-served-by-each-installation-and-carried-by-eh-os-contract-auth-not-attached-to-a-release-or-copied-into-a-project.md) | Building | Accepted (#542), amends D-51 in one clause: the `ehos.yaml` JSON Schema is served by each installation at `/schemas/ehos.yaml/<version>.json` and carried unchanged, pinned by SHA-256, by `eh_os_contract_auth`, which a project's editor and CI use; an EHOS release attaches no schema, and the application template keeps no copy in `.ehos/` |
| [D-112](adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md) | Governance | Extends D-31 and D-81: a domain's actor names the actors whose roles it may grant (`may_grant:`), carried by the manifest and approved as an expansion (D-10); the application exchanges the signed-in person's credential for one addressed to EHOS (RFC 8693), and EHOS invites (mailed only) and binds, or unbinds, a role the person's rule names, in that application and environment, recorded with the person and the workload |
| [D-113](adr/0113-how-long-a-sign-in-lasts-is-set-when-ehos-is-installed-and-every-application-is-told.md) | Governance | Amends D-66, extends D-56: two chart values set at install, `governance.signIn.absolute` and `idle` (default D-66's 12 hours and 1 hour), enforced by EHOS for every workload's client and given to every workload as `EHOS_SIGN_IN_ABSOLUTE` and `EHOS_SIGN_IN_IDLE`, which `eh_os_contract_auth` keeps its session by; one limit per installation |
| [D-114](adr/0114-a-disabled-person-is-not-permitted-a-pipeline-is-refused-at-the-plug-as-deployment-identity-and-names-its-environments-after-its-application.md) | Governance | Accepted (#530), amends D-110 where its code settled it: a linked person who is disabled is refused as `actor_not_permitted`, `actor_unknown` staying for an actor no link names; the plug answers 403 `deployment_identity` outside `:deployment_identity_api`, its `api.call` row keeping `forbidden`; a pipeline names the environments it makes `<application>-…`, or is refused as `name_not_its_own` |

From `D-24` onwards every decision is one file in [adr/](adr/README.md), in the MADR format; this
table lists them so the sequence stays in one place.

The groups below run Contract, Evidence, Governance, Building and running, Composition; numbers are
in the order they were taken, not in group order, because they never change once assigned.

### A. Contract

<a id="d-01"></a>*Superseded by [D-40](adr/0040-queries-in-the-contract-with-scope.md) (proposed, 25 September
2026): a query is declared in the contract and grants a capability, and its interface comes from
the model. Kept as written below so the reasons stay readable.*

**D-01 · The contract covers commands and facts. It does not cover queries.** The business contract
is code in the application repository, edited by developers, approved by the process owner,
versioned like any other code. It declares what changes things and what happened: commands, events,
processes, rules, assertions, dependencies. It says nothing about reads.

| Surface | Declared in the contract | Interface comes from | What a conflict check can assert |
| --- | --- | --- | --- |
| Events | yes | generated from the contract | declaration against consumers, an agreement-level check |
| Commands | yes | generated from the contract | declaration against callers and capabilities |
| Queries | no | extracted from the running server | structural only: route collisions, and routes no contract declares |

*Why:* A read changes nothing, creates no fact and carries no rule for a process owner to approve.
`invoice.added.v1` and `GET /invoices` are not two views of one thing, and a contract language
stretched to cover reads becomes an API description language with worse tooling.
*Consequence:* the interface story is deliberately asymmetric. Event and command specifications are
declarations of what was agreed. The query part of OpenAPI is an observation of what the code
exposes. Both are useful and they answer different questions, which [D-16](#d-16) keeps separate.
*Consequence:* an endpoint that changes state and is not a declared command is a contract violation,
not a documentation gap, and the composition check reports it as one.
→ [REQ-02](REQUIREMENTS.md#req-02), [REQ-04](REQUIREMENTS.md#req-04),
[REQ-12](REQUIREMENTS.md#req-12)

<a id="d-02"></a>**D-02 · Four levels, and the team boundary is not the deployment boundary.**

| # | Level | Owns |
| --- | --- | --- |
| 1 | Deployment unit | One artifact, one container, one runtime, one schema, one database user |
| 2 | Ownership unit | What one team owns. May differ from level 1: one deployment unit may carry two teams' domains |
| 3 | Process | One OTP application, one contract, its own tables |
| 4 | Module | Implementation detail inside a process |

- **The data boundary is the deployment unit, not the process.** One schema and one database user
  per project. Schema-per-process would protect against another process of the *same team*, which is
  not a threat, at the cost of a connection pool per process, which is a real operational burden.
- **Table ownership is a convention, not a database rule.** One schema and one user mean the
  database allows any process to read any table in the project. That is the price of avoiding a
  connection pool per process. Enforcement is partial and lives above the database: `boundary`
  refuses a reference to another process's schema module, which is the idiomatic path and the one
  generated code takes. A query naming a table as a string is invisible to it, and raw SQL is
  invisible to everything. The `prepare_query/3` hook sees every table in a query structurally,
  string names included, and would close the middle case. Not built, and the retrofit is one
  callback.
- **A call to a sibling process must not join the caller's transaction**, even when both run in the
  same runtime. In one BEAM with one Repo, joining it is the default. A default that couples two
  processes transactionally turns the later split into a semantic change, outbox or saga, rather
  than a data move, and it does so exactly when the split is needed.
- **What ownership buys, conditionally:** if the convention held, separating a process means moving
  tables rather than untangling them. Whether it held is a claim to verify at split time, not an
  assumption to rely on.
- **No cross-schema access, ever.** Another process's data is reached through its governed entry
  point, where authorization runs. Whether that entry point is reached by a function call or over
  HTTP depends on whether the two are in the same deployment unit, and the calling code must not know
  which. The generated client hides the transport, so moving a process into its own deployment unit
  later is a configuration change rather than a rewrite.
- **The container is the deployment unit, not the process.** One container holds the whole project
  and every OTP application inside it, so calls between processes stay function calls inside one
  BEAM, with no serialization, no network latency and no partial failure to handle. Processes of one
  project belong to one team, and the operating-system memory isolation a container per process
  would add protects that team from itself. Where isolation does become necessary, the split
  triggers below apply: the deployment unit divides in two, each half keeping its own container.
- **Erlang distribution does not cross a deployment unit.** Two deployment units on one host are two
  BEAMs, and distribution between them would put every process of one inside the other's reach:
  `:rpc` arrives past HTTP, past identity and past any capability check. Each node gets its own
  cookie, and nothing in the platform enables distribution between deployment units. Inside one
  deployment unit the question does not arise, because there is one node.
- **For an auditor the control is the database role, not the container.** Neither NIS2 nor ISO 13485
  prescribes topology; both ask for a control that can be demonstrated. A `GRANT` can be
  demonstrated; a code-review convention cannot. *Confirm with whoever runs the audit before this is
  promised to a client.*

*Why:* A state change and its event have to commit in one transaction, which is why the processes of
one project share a runtime. A shared runtime needs stated split triggers, or the dependency graph
and the failure domain quietly become everyone's problem.
*Split triggers.* A deployment unit divides when one of three things happens, and not before: a
dependency conflict between two teams' libraries, release cadence starting to hurt, or an audit
requirement for provable isolation.
*Consequence:* inside a project, isolation between processes is a convention enforced only on the
idiomatic path, not a database-enforced control. Acceptable while a project is one team's; it is the
third split trigger when it stops being. A later upgrade path exists without splitting: one
connection pool with `SET ROLE` per transaction.
*Consequence:* "bounded context" and "deployment unit" are different things, and the product
language must follow. → [REQ-03](REQUIREMENTS.md#req-03), [REQ-04](REQUIREMENTS.md#req-04),
[REQ-07](REQUIREMENTS.md#req-07)

<a id="d-03"></a>**D-03 · Two event logs, in two places, doing two different jobs.**

| | Domain log | Integration stream |
| --- | --- | --- |
| Owned by | the application | the platform |
| Lives in | the application's own schema | EHOS |
| Written | in the same transaction as the state change | after that commit, by a relay reading the outbox |
| Holds | every fact the process produces | only the subset other applications were promised |
| Governed by | the process contract | its own contract, permissions and retention |
| Read for | conformance, which reads nothing else | one application reacting to another |

An event reaches the stream through a transactional outbox: it is written to an outbox table inside
the same transaction as the state change, and a relay publishes it afterwards. That is how a commit
and a publication stay consistent without a distributed transaction.

*Amended by [D-41](adr/0041-integration-events-publish-consumes-and-inbox.md) (proposed, 25 September
2026):* in an application built on `ehos-contract` v2 the domain log is the outbox. The relay is a
checkpointed subscription over the log, and there is no outbox table. An integration event is a
`publish` declaration, which is the "own contract" in the table above, and the application manifest
registers it. The two logs and every reason below stand.

*What one integration event carries.* Enough for the consumer to do its normal work without calling
back. An event carrying only an identifier leaves the consumer stuck whenever the producer is down,
which is the autonomy asynchrony was bought for. An event carrying the producer's whole state makes
the consumer depend on the producer's internals. Enough for the normal reaction, and no more.

*Why conformance reads the domain log and not the stream:* a broker expires messages. If the evidence
lives on the broker, "was the invoice that was due in March ever issued?" stops having an answer once
March has scrolled off. How long the evidence survives has to be the application's decision.

*Why only a subset reaches the stream:* every published event is something another team can subscribe
to, and therefore an interface that cannot change without breaking them. Publishing all twenty-nine
internal facts of a process publishes twenty-nine interfaces nobody agreed to.

*Consequence:* tracing one business process across two applications needs an identifier present in
both logs, so correlation identifiers exist from the first commit. They cannot be added later,
because the events already written will not have them.

*Consequence:* historical and current data come from the owner's API, not from replaying the stream.
There is no archive tier, no queryable history and no promise to rebuild a view from the beginning.
At back-office volume, meaning thousands of visits a month and hundreds of employees, a query to the
owner is fast enough; queryable event history is a data-warehouse product rather than this one.
→ [REQ-03](REQUIREMENTS.md#req-03), [REQ-13](REQUIREMENTS.md#req-13)

<a id="d-04"></a>**D-04 · At-least-once delivery; idempotency is a contract property.** Outbox, stream, inbox, all
at-least-once. The contract declares which payload fields make two occurrences the same fact; the
key must include what distinguishes facts, not only what groups them.
*Why:* No transport delivers exactly-once. Declaring which fields make two occurrences the same fact
puts the problem in one reviewed place instead of silently in every handler. →
[REQ-06](REQUIREMENTS.md#req-06)

<a id="d-15"></a>**D-15 · The command is a declaration, and the capability is derived from it.** A command declares
its name, the process it belongs to, the events it may emit, and which principal types may issue it.
The capability that governs it is a function of that declaration: `sales.win_opportunity` is derived
from `command :win_opportunity` in the Sales contract, never authored as a separate string in a
separate list. An application may declare commands only under its own namespace.
*Why:* A separately edited catalogue of permission names drifts from the commands the moment one is
renamed, and nothing catches it, which is the exact failure this product exists to detect.
*Consequence:* this closes [G-4](#g-4). Capability naming, granularity and namespace
ownership stop being an open design question and become properties of a declaration.
*Consequence:* three permission surfaces exist and only two of them are the contract's. Command
authorization is declared here. Subscription authorization belongs to the integration contract
between applications, not to a process contract. Query authorization (row-level, tenant-level,
field-level) stays with the application, because it is about the shape of data rather than about the
agreement. That third surface is where data leaks live, and the platform currently offers it nothing
([G-9](#g-9)).
*Narrowed by [D-40](adr/0040-queries-in-the-contract-with-scope.md) (proposed, 25 September 2026):*
a query is now declared, and its capability is derived the same way. One `scope` field, compared
for equality with values a role binding carries, is the contract's. Everything beyond that one
field stays with the application. Subscription authorization is declared by `consumes` and
enforced by the transport adapter ([D-41](adr/0041-integration-events-publish-consumes-and-inbox.md)).
*Consequence:* the declaration has three consumers, not one. The SDK, and through it the CLI and
MCP, are generated from the same declaration the capability is derived from ([D-12](#d-12)).
*Consequence:* the denial test is generated. Calling a command without its capability must be
refused, and that is mechanical.
*Corrected by [D-43](adr/0043-verifier-as-built-authorizes-in-the-engine.md) (27 September 2026):*
the engine cannot drive a host's entry point, so the check is a helper of `eh_os_contract_auth`
keyed by capability, which fails on a declared capability the host has not mapped to an entry. The granularity of a command is not checkable and is not checked;
it is a workshop judgement, the same class as whether something should be an event.
*Consequence:* authorization attaches to the command, never to the event. A fact cannot be
authorized, because it already happened. Preventing the fact means refusing the command; limiting
who sees it means the subscription surface and `retain` ([Security model](architecture/ARCHITECTURE-legacy.md#44-where-a-permission-actually-stops-something)).
*Requires:* a declaration the prototype does not have today. → [REQ-01](REQUIREMENTS.md#req-01),
[REQ-02](REQUIREMENTS.md#req-02), [REQ-04](REQUIREMENTS.md#req-04)

<a id="d-19"></a>**D-19 · Three kinds of workload, and only one of them needs a contract.**

|  | Deployed by EHOS | Contract in PNS | Gets from EHOS |
| --- | --- | --- | --- |
| Business application | yes | required | everything, plus conformance |
| Utility service — a converter, OCR, mail delivery, an application's frontend ([D-22](#d-22)) | yes | none | identity, deployment, environments, secrets, observability, egress |
| External system — e.g. a peer product consuming platform data | no | none | a registered identity and grants, like any other client |

A utility produces no business fact, so there is nothing for a process owner to agree to and nothing
to assert on. It still participates in conformance from the other side: whoever calls it declares it
as an `external` dependency in their own contract, named after the business fact rather than the
vendor, and a caller's run is marked *suspended* rather than *in breach* when that dependency was
unavailable.
*Why:* A contract exists so that a process owner can agree to something. Where no business fact is
produced there is nothing to agree to, and demanding a contract anyway would make a PDF converter a
governance artifact and block any workload written in another language.
*The rule that separates them, and resists abuse:* publishing an integration event requires a
contract. Serving requests does not. A workload that starts emitting business facts has stopped
being a utility, and admission says so.
*Consequence:* the utility category is multi-language from day one with no additional work. EHOS runs
a Python or Go service without PNS being ported. A business application in another language is a
different and much larger question that does not have to be answered to run the converter.
*Consequence:* a reference catalogue is a catalogue of processes, not of applications. Individual
processes resemble each other between companies; their combination almost never does. A reference is
forked and reworked, a few hundred lines of contract with the compiler pointing at whatever stopped
fitting, and it is deliberately incomplete, because a reference good enough to keep unexamined
produces the generic software this product exists to be an alternative to. After a fork there is no
upstream. → [REQ-05](REQUIREMENTS.md#req-05), [REQ-09](REQUIREMENTS.md#req-09)

### B. Evidence

<a id="d-05"></a>**D-05 · Declared versus observed is the product; the platform never inspects generated code.**
Interface checks answer whether the surface matches the contract. Conformance answers whether the
behaviour did. Neither reads the implementation.
*Why:* A unit test cannot see an invoice that was never issued, because nothing failed. Neither can
static analysis of the code that should have issued it.
*Consequence:* verification happens from inside the system, not by probing it from outside. A rule
states itself by example in the same event vocabulary the log records, so the specification and the
assertion are one artifact rather than two that drift.
→ [REQ-02](REQUIREMENTS.md#req-02), [REQ-04](REQUIREMENTS.md#req-04)

<a id="d-06"></a>**D-06 · Four verification moments, each answering a different question.**

| Moment | Question | Substrate | Fails what |
| --- | --- | --- | --- |
| Approval | Is this what we agreed? | Contract, read as a graph or a brief | The workshop, before anything is built |
| Compile | Does the code contradict the agreement? | Contract and code together | The build |
| Composition | Can these surfaces coexist? | Generated specifications across contracts | The deployment |
| Runtime | Did the agreed things happen? | Event log | Nothing; it reports |

*Why:* Approval is a verification moment, not a ceremony: it is the only gate where a human who
understands the business can catch a contract that is coherent, compiling and wrong. Composition is
a separate moment because a contract can be internally correct and still be incompatible with one
already in force.
*Consequence:* only the runtime moment is not a gate. A conformance breach is a finding for a named
person, never a red build. The moment it fails a build, people shape the log to keep the build green.
→ [REQ-02](REQUIREMENTS.md#req-02), [TESTING.md](TESTING.md)

<a id="d-17"></a>**D-17 · The approved artifact is the contract. Every other view is a read-only rendering.** The
graph a stakeholder reads, the brief they take to a meeting and the generated specifications are
renderings of one artifact, regenerated from it and never edited. Approval attaches to a contract
version. Correcting something means correcting the contract and regenerating.
*Why:* A picture adjusted before a meeting is a second editable representation of the agreement: the
drift this product exists to detect, reproduced in the artifact the client signs.
*Consequence:* the rendering must be good enough to be read by someone who will not read code. That
is a product requirement on the renderer, not an excuse to let the picture diverge.
→ [REQ-02](REQUIREMENTS.md#req-02), [PE-02](REQUIREMENTS.md#pe-02)

<a id="d-13"></a>**D-13 · No answer is never reported as a negative answer.** A process with zero runs, work still
queued, a path never attempted and a path attempted-and-failing are four distinct states and are
never collapsed. Unverified is a state the console shows, not a silence.
*Why:* False positives train people to stop opening the report. Three of these four states were
discovered only by building it; they are not theoretical.
→ [REQ-04](REQUIREMENTS.md#req-04), [PE-04](REQUIREMENTS.md#pe-04)

### C. Governance

<a id="d-07"></a>**D-07 · Five principal types, one authorization path.** Human, agent, application runtime identity,
deployment identity, and a delegated end user. An agent holds its own credential and its own grants.
Every principal reaches an operation through the same authorization decision.
*Why:* An agent on a shared service account, or one impersonating a person, leaves no answerable
question about who did what, and [PE-01](REQUIREMENTS.md#pe-01) requires demonstrating a *denied*
agent action.
*Consequence:* an agent's grants may never exceed its owner's. Without that rule, creating an agent
is a privilege-escalation path.
*Consequence:* because commands are declared ([D-15](#d-15)), an agent's possible actions are
a finite, enumerable list that can be printed and approved by a process owner. A system without
declared commands cannot produce that list.
*Consequence:* the safety mechanism for agents is the conformance layer, not the permission layer.
Permissions answer whether an action was allowed; they cannot catch an agent that did seven permitted
things and left the process broken. A trace assertion can, and does not care whether the actor was a
person.
*Not an agent:* something that does what it was told on a schedule. That is a command issued by the
application, and it needs no agent identity. An agent is something that decides what to do.
*Deferred:* acting on behalf of a named person ([G-3](#g-3)). In v1 an agent acts in its
own name, and the whole agent surface is built to the minimum that
[PE-01](REQUIREMENTS.md#pe-01) requires. → [REQ-01](REQUIREMENTS.md#req-01),
[PE-01](REQUIREMENTS.md#pe-01)

<a id="d-08"></a>**D-08 · One installation per company, one control plane, two database instances, no tenants.**

*Amended by [D-57](adr/0057-several-production-environments-and-resources-apart.md) (accepted, 29
September 2026):* an installation may have several production environments, one per region, and
"two instances" becomes a rule: a data resource serves production environments or non-production
ones, never both. The reason below stands.

- **One installation serves one organization.** Each company stands up its own EHOS. There is no
  multi-company deployment and no hosting model, which closes a question the research repository
  left open across twenty-two iterations.
- **The platform has no notion of tenant.** If an application needs row-level separation for its own
  customers, that is the application's implementation decision and nothing in the platform (secrets,
  transport, registry) knows about it.
- **Environments are objects inside one control plane**, not separate installations: one hard
  production plus environments created on demand and destroyed. One console shows everything.
- **Production data services are physically separate from non-production ones.** Two instances, not
  one and not N.

*Why:* The threat is not access, which roles handle. It is resources. Environments are created by a
developer or CI with one command and without review; a migration, an unindexed report, three
environments for three pull requests, or a bulk import then compete with the client's production
system for connections, CPU and disk. None of that is malicious, and a database role prevents none
of it.
*Why:* One control plane rather than one per environment, because three control planes are three
upgrades and no view across them.
*Consequence:* the schema name is project × environment, and production sits on a different server
from everything else. → [REQ-11](REQUIREMENTS.md#req-11)

<a id="d-09"></a>**D-09 · The ambition is a certified environment that applications inherit from. The mechanism
underneath is evidence, and we never certify ourselves.**

Instead of every company certifying every application separately, the environment is certified once
and applications running inside it are shown to meet the same standard, because rules that force the
required behaviour are attached to the contract at the point where code is produced. This is now the
lead commercial argument, and NIS2 is part of it rather than excluded from it.

*Staged, because nobody knows yet whether the second step is reachable:*

| Step | Claim | Risk |
| --- | --- | --- |
| 1 | The platform makes certification easier for an application running on it: the evidence an auditor asks for is produced as a by-product | Low. This is what the contract and the conformance report already do |
| 2 | An application inherits from a certified bundle | Unknown. Nobody in the team knows whether a certification body will accept an inherited claim |

If step 2 turns out to be unreachable, step 1 still sells. Structuring it this way is what keeps the
promise recoverable.

*Why:* A certificate is issued by a certification body, not by us. The platform produces the
evidence: this obligation is bound to these controls, and here is proof they ran. "We are compliant"
is a claim; "we hold a certificate covering this and this" is a document, and only the second is
sellable to a regulated buyer.
*Consequence:* an administrator binds obligations to controls from a fixed, small catalogue; they do
not author new rules. A policy engine with a rule language is a separate product and is not in v1.
*Consequence:* the uncovered list is a deliverable, not an omission, and it becomes more important
once certification is the claim, because it is what bounds the claim.
*Blocked on:* a conversation with someone who certifies professionally, about what must be met, what
can be inherited from an environment, and what stays with the application regardless. This is cheap,
it is first, and no promise should be made to a client before it happens.
→ [REQ-07](REQUIREMENTS.md#req-07)

<a id="d-10"></a>**D-10 · Requested versus granted, scoped to application × environment × capability.** An
application declares the capabilities it needs; the platform decides whether to grant them. A change
that expands the requested set blocks deployment until approved by whoever the environment's policy
names.
*Why:* This makes a change that expands trust an explicit security event rather than a diff nobody
read. → [REQ-01](REQUIREMENTS.md#req-01), [REQ-04](REQUIREMENTS.md#req-04),
[REQ-07](REQUIREMENTS.md#req-07)
*Extended, 25 September 2026 (both proposed):* a grant to a person, a role binding, can carry
values of a scope field ([D-40](adr/0040-queries-in-the-contract-with-scope.md)). The capability
`<name>.subscribe`, derived from a `consumes` declaration, is one an application requests and is
granted per environment ([D-41](adr/0041-integration-events-publish-consumes-and-inbox.md)).

<a id="d-18"></a>**D-18 · A process names an accountable owner. Who enforces a rule is derived, not declared.**
Every process names the role accountable for it: a role, never a person's name, because names go
stale and a report addressed to someone who left is a report nobody reads. That is the addressee
when conformance says a rule was breached.

[REQ-02](REQUIREMENTS.md#req-02) also requires the model to identify which rules the platform
enforces, which the application code implements, and which a person decides. That classification is
not a field. It follows from which construct was used:

| Construct | Enforced by | A breach means | Goes to |
| --- | --- | --- | --- |
| A rule with a decision function | Application code | An implementation defect | The developer |
| An assertion with a deadline | The platform | The platform failed to watch, or the work never happened | Us, then the process owner |
| A command only a human principal may issue | A person | The process failed; the code was correct | The process owner |

*Why:* A field saying who enforces a rule can contradict the construct that actually enforces it,
and then the report routes a developer's defect to a process owner as a question about their
process. That failure mode has already been met once, in the distinction between *never attempted*
and *attempted and failing*; the answer then was to derive rather than declare, and it is the answer
here.
*Consequence:* the third row depends on commands declaring which principal types may issue them,
which is [D-15](#d-15). Without that declaration the classification is not derivable and the
key comes back.
*Consequence:* responsibility *between* contexts, meaning which context owns a business fact, is not
in a process contract at all. It is a relationship between contracts and belongs to the composition
layer ([D-16](#d-16)). → [REQ-02](REQUIREMENTS.md#req-02),
[REQ-04](REQUIREMENTS.md#req-04)

<a id="d-21"></a>**D-21 · An organization imposes rules that every contract inherits.** A company decides a standard
once (a payment above a threshold needs a second approval, every outgoing message is reviewed, a
personal-data field must be dropped from any event) and that rule is pulled into every contract
rather than restated in each. Contracts remain the property of their process owners; organization
rules are a layer above them, owned by whoever is accountable for the standard.
*Why:* A standard restated in each contract means a change to the standard is a change to forty
contracts, and nobody can tell which ones were missed.
*Consequence:* a contract now has two sources of obligation, and the report has to distinguish them.
A breach of a process rule goes to the process owner; a breach of an organization rule goes to
whoever set the standard. That is the same routing argument as [D-18](#d-18).
*Consequence:* this is what makes [D-09](#d-09)'s certification ambition mechanically
possible. An environment can only be certified if the behaviour it guarantees is attached to every
contract in it, not hoped for.
*Unbuilt and undesigned.* No prior work covers it, the prototype has no equivalent, and the shape it
takes (a declaration, a check, or a generated addition to each contract) is open.
→ [REQ-07](REQUIREMENTS.md#req-07), [REQ-01](REQUIREMENTS.md#req-01)

### D. Building and running

<a id="d-11"></a>**D-11 · Generation is layered; only decision functions are stochastic; generated and hand-written
code are physically separated.** The contract is reviewed by a human, the one mandatory gate.
Structure is deterministic. A decision function goes to a model one at a time, each with its
approved example already present as a test. Migrations are append-only.
*Why:* A stochastic step with no acceptance criterion is ordinary code generation with extra steps,
so every model call carries its approved example as a test. Generated code becomes a fork the moment
someone edits it, so it is never regenerated in place.
*Generation is not the product; it is what makes the contract worth writing.* If writing a contract
saved nobody any work, nobody would write one, and then there would be no conformance either.
Generation buys adoption of the contract; the contract buys conformance; conformance is the product.
The corollary is that the generator stays small deliberately: generate exactly enough that the
contract pays for itself, and no more.
*Consequence:* generation has two inputs, not one. The contract carries invariants, error paths and
what conformance asserts on. Workshop material in the repository carries vocabulary, examples and
shapes. What must be deterministic is only what the contract asserts on; a generated form may come
out differently on two runs and nothing is worse for it, because no assertion depends on its shape.
That is why commands need not declare parameter types, and why [D-15](#d-15) can stay thin.
*Consequence:* workshop material is documentation nothing verifies. It can go stale, and when it
does, generation quality degrades silently ([G-11](#g-11)).
→ [REQ-12](REQUIREMENTS.md#req-12), [REQ-02](REQUIREMENTS.md#req-02)

<a id="d-12"></a>**D-12 · One generated client; the CLI, MCP and the frontend are three consumers of it, and none is
privileged.** Because commands are declared ([D-15](#d-15)), the client of an application is
generated from its contract rather than written three times. The CLI wraps that SDK, MCP wraps the
same SDK, and the application's frontend calls it like any other consumer. All three reach the same
authorization decision, and any of them may be replaced by something a client wrote.
*Why:* A console with a privileged private API becomes a second security model nobody reviews.
*Why:* An application's commands belong on the command line on the same footing as on its screens,
because a callable command is what lets a customer drive the process from their own systems.
*Consequence:* [REQ-08](REQUIREMENTS.md#req-08) and [PE-08](REQUIREMENTS.md#pe-08) stand as written.
Parity between the frontend and the CLI is not a target the team hits by hand; it falls out of one
generated client, which is what makes the requirement affordable. What `PE-08` should add is that no
surface has a back door.
*Consequence:* the reason for the programmable surface is commercial, not ergonomic. A company can
outsource a process to a supplier and drive it from its own systems only if the supplier's commands
are callable; a frontend alone does not make a product part of someone else's infrastructure.
*Consequence:* the frontend shell composing navigation across applications has nothing to compose
until there are two, so it is not a v1 surface. An application's own screens belong to the
application. → [REQ-08](REQUIREMENTS.md#req-08), [REQ-14](REQUIREMENTS.md#req-14)

<a id="d-22"></a>**D-22 · A frontend is a declared workload, and its unit is the product, not the process.** Screens
over the headless core are in scope, not a later nice-to-have: every application needs them and
somebody builds them either way. A frontend is registered in the console like any other workload, in
the utility category of [D-19](#d-19) — deployed by EHOS, no contract of its own, because it
produces no business fact. It calls the generated clients of the applications it serves
([D-12](#d-12)), and it may call several of them.

- **One frontend per product, not per process.** A CRM is on the order of fifty processes. Fifty
  micro-frontends to cover one CRM is the wrong unit; the frontend follows the deployment unit and
  the thing the client bought.
- **Inside the application, or beside it.** A frontend that serves only the application it ships
  with may live inside that application's workload, as a second endpoint in the same runtime — the
  usual case for a server-rendered interface, and the one [ARCHITECTURE.md §2.5](architecture/ARCHITECTURE-legacy.md#25-how-it-is-reached)
  describes. It becomes a workload of its own, in the utility category, once it serves several
  applications. Either way it declares what it serves, and exposure is EHOS's decision. The
  separate case is the one that reaches [G-3](#g-3).
- **Consistency comes from a shared design system pulled in as a library**, kept in its own project,
  not from a rule that every team should look the same. That is the mechanism that has already worked
  once inside the group.
- **The EHOS shell owns what belongs to the user rather than to an application:** notifications,
  settings, navigation across applications. That is why it is a shell and not only a menu, and it is
  still not a v1 surface, because it composes nothing until there are two applications.

*Why:* An API that returns half of what a view needs leaves the same work undone in every project,
and Enterprise buyers ask for the screens.
*Sequencing:* one application with its own frontend first. Composition across thirty or forty
applications is a later question and answering it now would be answering ahead of the evidence.
*Deferred:* the network and authorization layer in front of a frontend that reaches several
applications on behalf of a logged-in person. That is [G-3](#g-3), end-user delegation,
reached from a new direction.
→ [REQ-08](REQUIREMENTS.md#req-08), [REQ-12](REQUIREMENTS.md#req-12),
[REQ-14](REQUIREMENTS.md#req-14)

<a id="d-14"></a>**D-14 · EHOS is built by using it, and the data plane survives the control plane.** The platform's
own governance runs as an application on the platform as soon as that is possible. Independently:
running applications, their data and their in-flight work keep working when the control plane is
unavailable; only changes to desired state stop.
*Why:* In a self-hosted deployment the control plane may be a single machine, and its outage must
not be an outage of every client application.
→ [REQ-01](REQUIREMENTS.md#req-01), [REQ-11](REQUIREMENTS.md#req-11)

<a id="d-20"></a>**D-20 · Two editions, and the line runs through cross-application consistency.** Community is open
and complete for one application: contract, generated structure, event log, conformance, report.
Enterprise is a fork of Community and holds what an organization needs rather than what one team
needs: consistency across applications, impact analysis of a change, many repositories, SSO/SAML.
*Why:* The business is a product business. Revenue from services around a fully open engine is a
different company.

|  | Community | Enterprise |
| --- | --- | --- |
| Contract, event log, single-application conformance and report | ✓ |  |
| Outbox, relay, inbox: the plumbing two applications need to cooperate | ✓ |  |
| Registry of what exists: applications and their manifests, people, role bindings, deployments | ✓ |  |
| Reasoning across registry entries: specification diff, conflict classes, impact analysis, conformance seen across applications |  | ✓ |
| SSO/SAML, many repositories |  | ✓ |

The free edition is the trial, and its job is to be good enough that someone wants the paid one. So
adding a second application must not be made difficult; that would block the only conversion event
there is. What requires Enterprise is keeping two applications consistent, which is a different thing
and is genuinely hard without a registry. The split is confirmed as binding from the first commit
rather than a later packaging exercise, because a registry written without it cannot be divided
afterwards without a rewrite.

Three things the line implies:

- **The plumbing is free; the assurance is paid.** The naive split puts anything involving two
  applications above the line. Two applications must be able to cooperate on Community. What
  Community cannot tell you is whether their contracts still fit together, and that question only
  becomes urgent once they do cooperate.
- **The registry is split down the middle, not assigned to one side.** Deploying anything requires a
  registry, so it is Community. What is Enterprise is reasoning across its entries. That is the
  hardest part of the rule to hold, because it runs through a single component.
- **Community has to expose the seams Enterprise plugs into, even where Community never uses them.**
  Enterprise is a fork of Community, and a fork that has to restructure what it forked stops being a
  fork within a year. The registry must surface what cross-application analysis needs from the first
  commit, whether or not anything in Community reads it.

*Consequence:* an Enterprise customer receives the source, because a platform a company builds its
processes on cannot be a vendor lock. Releasing source is not the same as open source: Enterprise
needs a licence permitting use and modification while forbidding redistribution, which Apache 2.0
does not do. Leakage of Enterprise source is a contractual risk, not a technical one, and is
addressed as such.
*Consequence:* installation and onboarding must be performable by someone outside the team, because
delivery goes through a partner network. That is a far stronger requirement on documentation and
tooling than a deployment done by the people who wrote it, where anything unclear can be asked about.
→ [REQ-05](REQUIREMENTS.md#req-05), [REQ-09](REQUIREMENTS.md#req-09)

<a id="d-23"></a>**D-23 · Kubernetes runs the workloads, k3s on-premises and a managed cluster in a cloud; EHOS is
an operator on it, and the governance plane holds no infrastructure permission.** *Status: accepted
(by the user, 16 October 2026, on #519).*
EHOS defines three kinds of cluster object — environment, application, deployment. The governance
plane writes only those; an operator with narrow permissions, in managed namespaces only, turns them
into namespaces, workloads, addresses, network rules, secrets and entry points; admission refuses
anything privileged or from outside the allowed registry. How it looks is in
[ARCHITECTURE.md §5.8](architecture/ARCHITECTURE-legacy.md#58-where-it-physically-runs).
*Alternatives considered.* **Docker inside the EHOS container** — needs a privileged container,
which is root on the host by another name, and every EHOS restart takes the client's applications
down with it, breaking [D-14](#d-14). **EHOS beside the applications with the Docker socket
mounted** — whoever holds the socket is root on the host, and the component holding it would be the
one serving the console, the API and agents. **A small EHOS agent on each host driving Docker** —
sound, and the research repository's direction, but it means writing reconciliation, restarts,
rolling updates, health checks, addressing, network isolation and ingress ourselves, and a cloud
would still need a second, unrelated provider.
*Why:* the loop that converges desired with actual state is the core of Kubernetes, so
[G-20](#g-20) gets a mechanism rather than a block to build, and the data plane keeps running while
anything above it is down, as [D-14](#d-14) requires. Existing mechanisms give proposed answers to
[G-19](#g-19) (entry-point routes generated from the registry), [G-1](#g-1) (egress rules derived
from declared dependencies) and [G-2](#g-2) (audience-bound workload tokens verified locally). One
provider covers on-premises and cloud, differing only in bindings.
*Consequence:* whoever installs and maintains an installation must be able to look after a cluster.
With delivery through partners ([D-20](#d-20)) that is the largest cost here, and it has to be
confirmed with the first partner before it is promised.
*Consequence:* Kubernetes is a detail of the runtime provider. `ehos.yaml` never names a cluster
concept, `kubectl` is break-glass, and manual changes in managed namespaces are overwritten.
*Consequence:* EHOS ships as one versioned distribution — object definitions, governance plane,
operator, telemetry collector, admission, data services, entry point — pinned by digest per EHOS
version. Client applications are never part of it; they arrive through EHOS, so upgrading the
platform and deploying an application are independent. Platform components are ordinary workloads,
and the collector is a shared service rather than a sidecar of the governance plane.
*Consequence:* the gaps are not closed by this entry. Each proposed mechanism has limits named in
§5.8 — rules by domain name need a network layer supporting them, and workload tokens identify
workloads, not a person acting through one ([G-3](#g-3)).
→ [REQ-01](REQUIREMENTS.md#req-01), [REQ-09](REQUIREMENTS.md#req-09),
[REQ-11](REQUIREMENTS.md#req-11)

### E. Composition

<a id="d-16"></a>**D-16 · Verification runs in two stages: everything in an ephemeral environment, nothing at the
target.** Generating a query interface requires a running server, and running a server requires
migrations. Doing that on the target environment means a failed check leaves a migrated database
behind the old running version. So it does not happen there.

*Note, 25 September 2026:* under [D-40](adr/0040-queries-in-the-contract-with-scope.md) (proposed)
the query interface is generated from the model, so the first sentence stops being a reason. The
two stages stand for the others: contract tests with real writes, and a running instance whose
served digests must match the ones recorded at build.

| Stage | Where | What runs | Produces |
| --- | --- | --- | --- |
| Build | A throwaway environment created for this candidate | Boot, migrate, generate and extract specifications, contract tests with real writes, composition checks against every contract already in force | A verified status and the specification digests |
| Deploy | The target environment | Artifact digest matches the verified one, the running instance reports the same specification digests, readiness is green, migrations, activation | An active deployment |

*Why:* A candidate exercised against production bindings can write production data, and a candidate
that fails after migrating has made the deployment harder to reverse than it was before.
*Consequence:* the target environment never runs an unverified candidate, and migrations have one
unambiguous place in the lifecycle: after verification, before activation.
*How the deploy-stage check works.* A running application serves its own generated specifications at
an endpoint, so EHOS can ask an instance what it believes it exposes and compare that with the digest
recorded at build. The endpoint is verification, not the source of truth: the versioned specification
comes from the deployment package, which is what lets EHOS run composition checks before a workload
starts rather than discovering the contract after it boots. An instance whose endpoint disagrees with
its recorded digest is not activated.
*Consequence:* the ephemeral environment does not de-risk the migration itself. A migration that
passes on a seeded database can fail or take hours on production volume, because the difference is
the data. The mitigation is expand/contract, meaning migrations that leave the old and new code both
able to run against the schema, and that is a rule on how migrations are written rather than
something an environment can provide.
*Consequence:* the candidate needs its dependencies. Default is a mock generated from the depended-on
contract; a verified artifact of the real dependency is the deliberate upgrade; a remote environment
is never a silent default. → [REQ-04](REQUIREMENTS.md#req-04), [REQ-11](REQUIREMENTS.md#req-11)

**What "conflict" means.** The composition check needs a closed list or it is intuition. Five
classes, in increasing order of how hard they are to detect:

| # | Class | Example | Detectable from |
| --- | --- | --- | --- |
| <a id="c-1"></a>C-1 | Name collision | Two contracts declare the same event name or the same route | Declarations alone |
| <a id="c-2"></a>C-2 | Namespace violation | Delivery declares a command or event under `payroll.` | Declarations plus application identity |
| <a id="c-3"></a>C-3 | Schema incompatibility | A producer stops emitting a field a declared consumer reads | Specification diff against consumers in force |
| <a id="c-4"></a>C-4 | Version skew | A `v1` consumer remains while only `v2` is produced | Specification diff plus active deployments |
| <a id="c-5"></a>C-5 | Duplicate ownership of a business fact | Two contexts both emit "invoice issued", each meaning something different | Not mechanically; see [G-10](#g-10) |

[C-1](#c-1) and [C-2](#c-2) are compile or admission checks and are cheap. [C-3](#c-3) and [C-4](#c-4) need the dependency graph and
are the reason contracts are registered centrally at all. [C-5](#c-5) is semantic and is not solvable by
diffing specifications: two contexts can legitimately both care about invoices, and telling a genuine
conflict from a legitimate translation is a modelling judgement. The platform's honest role there is
to surface the candidate pairs and let a human decide, which is the same line [D-06](#d-06) draws around
approval.
