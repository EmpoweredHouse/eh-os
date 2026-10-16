# EHOS architecture, the old document

> **This is the old architecture document, kept while it is rewritten top-down**
> ([D-106](../adr/0106-the-architecture-is-described-in-three-levels-as-its-parts-and-their-maturity-and-everything-else-is-linked.md)).
> Start at the new [ARCHITECTURE.md](../ARCHITECTURE.md). The [glossary](glossary.md) is the
> normative list of words, and the areas are [platform and ecosystem](platform.md),
> [the agreement](agreement.md), [the application](application.md),
> [the system of applications](system.md), [authority](authority.md), [operation](operation.md),
> [evidence](evidence.md) and [across the areas](cross-cutting.md). Until a concept's page is
> written, this document still holds its material, and the concept's page links the section.
>
> **Do not rely on these claims, which the audits on
> [#519](https://github.com/EmpoweredHouse/eh-os/issues/519) found wrong and which are still below:**
>
> - [§2.5](#25-how-it-is-reached) and [§5.8](#58-where-it-physically-runs) say nothing exposes
>   a workload to the outside. [D-55](../adr/0055-operator-realises-environments-and-deployments.md)
>   decided it: the operator writes a route for each exposed port. What
>   [G-19](../ADR.md#g-19) still leaves open is how a caller's identity reaches the command entry
>   point.
> - [§2.5](#who-is-calling) says a running application has no credential of its own.
>   [D-81](../adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)
>   gives it one for reading the people directory: in one environment it signs in as itself, a
>   workload principal.
> - [§5.8](#the-clusters-one-idea) calls open what a workload is given at start.
>   [D-56](../adr/0056-what-a-workload-is-given-at-start.md) decided it.
> - [§5.1](#51-what-a-workload-asks-for) describes `ehos.yaml/v1`, with an example that
>   contradicts it. The current format is in [ehos-yaml.md](../ehos-yaml.md).
> - [§5.8](#how-ehos-is-delivered) describes installing EHOS only as `mix ehos.cluster up` does it
>   locally. An installation is made with `ehosctl install` through `ehos_platform`
>   ([D-79](../adr/0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md),
>   [D-92](../adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md)).
> - [D-40](../adr/0040-queries-in-the-contract-with-scope.md)'s scope field and
>   [D-41](../adr/0041-integration-events-publish-consumes-and-inbox.md)'s integration events are
>   described as settled. Both records are proposed, so both are planned.
> - Where it says "operator" for a person, it means the installation administrator
>   ([D-109](../adr/0109-the-person-who-runs-an-installation-is-its-installation-administrator-and-operator-names-only-ehos-s-role.md)).
> - Its stage names and dates are status, which [ROADMAP.md](../ROADMAP.md) keeps.

**Status: the target design, with the skeleton, identity and the first deployment built.** This
document says how the platform is shaped: what the parts are, what each owns, where the boundaries
lie, how the parts interact, and which properties hold everywhere. It does not argue for the
shape. Why each choice was made, what it beat and what it costs is in [ADR.md](../ADR.md)
(`D-01`–`D-23`) and [adr/](../adr/README.md) (`D-24` on), together with the gaps `G-xx` this document
points at where they fall. When this document and a
decision record disagree, one of them is corrected in the open: a stale section is rewritten, a
changed mind gets a new record. Neither is left to drift.

Roadmap Stage 5 closed as EHOS 0.3.0 in October 2026, and Stage 11, the people directory, as EHOS
0.4.0 ([evidence/stage-3.md](../evidence/stage-3.md), [evidence/stage-4.md](../evidence/stage-4.md),
[evidence/stage-5.md](../evidence/stage-5.md), [evidence/stage-11.md](../evidence/stage-11.md),
[CHANGELOG.md](../../CHANGELOG.md)). What exists from
Stage 3: one Phoenix application that starts as the governance plane or as the operator
([D-26](../adr/0026-one-image-two-roles.md)); the three cluster objects
([D-28](../adr/0028-cluster-api.md)); an operator that watches them and reports status and realises
nothing yet; the distribution chart with the governance database
([D-30](../adr/0030-distribution-chart-waits-and-encrypts.md)); an image built by CI and published by
digest; one command that brings all of it up on a local cluster, and cluster tests that prove the
governance plane's refusals. What exists from Stage 4: people who sign in to the console by
invitation; role bindings scoped to the platform, to one application, or to an application in one
environment; application manifests with a version in force per environment; an audit record the
governance plane's server cannot change; and Ed25519 credentials, whose keys are published as a
JWKS ([D-31](../adr/0031-roles-and-the-union-credential.md) to
[D-39](../adr/0039-audit-record-of-platform-decisions.md)). An application built on `ehos-contract`,
once it has fetched those keys, verifies credentials and decides by itself, EHOS stopped or not
([D-43](../adr/0043-verifier-as-built-authorizes-in-the-engine.md)). What exists from Stage 5:
`ehos.yaml` defined and checked by EHOS ([D-51](../adr/0051-ehos-yaml-is-defined-by-ehos.md)); the
manifest `ehos.manifest/v2`, offers and needs in one document
([D-52](../adr/0052-one-manifest-generated-at-deploy-offers-and-needs.md)); production environments
the operator realises as namespaces; data resources, and a binding that gives an application a
schema with an owner and a runtime role
([D-54](../adr/0054-resources-bindings-and-a-schema-with-two-roles.md)); deploying an image by digest,
which the operator runs with its database, its address and its certificate; its status reported
back, with the last available workload put back when a rollout stalls and a change made by hand
undone ([D-55](../adr/0055-operator-realises-environments-and-deployments.md),
[D-65](../adr/0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md));
and a page saying that EHOS is unavailable while the governance plane has no ready pod. The
application keeps serving, EHOS stopped or not. The CLI is Stage 7, environments and promotion
Stage 8, signing in to an application in a browser Stage 9 ([ROADMAP.md](../ROADMAP.md)). Each part
below opens with what is still open in it, and the tables in
[§4.4](#44-where-a-permission-actually-stops-something) and
[§5.8](#58-where-it-physically-runs) say what is built.

The document is organised as six areas along one line, from what was agreed to whether it is still
true. Read in order, it is the whole system; read one part, it is that part. After the six parts
come the things that cut across all of them: where state lives, what has a lifecycle, what must stay
replaceable, and the properties no component may break. Where something is easier to show than to
state, it is shown with Sales and Delivery, the repository's reference contexts from
[examples/bounded-contexts.md](../examples/bounded-contexts.md). Every rule here is written to survive
deleting the example. Per-component specifications become `VISION_<component>.md` documents, per
[BUILDING.md](../BUILDING.md).

---

## The question, and the six areas

A company's software drifts away from what the business agreed it should do, and nothing fails when
it happens. An invoice that should have been issued is not issued. No exception is raised, no
dashboard turns red, because there is no error for code that never ran. Tests say a module works.
Monitoring says the server is up. Neither answers the question this platform is shaped around:

> Does the deployed software still do what the company agreed it should do?

Answering it needs three things. The agreement has to be an artifact with an owner and a version.
What actually happened has to be recorded in the same words the agreement uses. And the two have to
be compared, with the difference reaching someone who can act on it. Everything in this document sits
in one of six places along that line.

```mermaid
flowchart LR
    A["1 · The agreement<br/>what the business decided"] --> B["2 · The application<br/>one process, running"]
    B --> C["3 · The system<br/>applications cooperating"]
    C --> D["4 · Authority<br/>who may do what"]
    D --> E["5 · Operation<br/>getting it running,<br/>and keeping it running"]
    E --> F["6 · Evidence<br/>whether it still matches"]
    F -. corrections .-> A
```

### The words it uses

The normative glossary is now [glossary.md](glossary.md), which the console, `ehosctl`
and the diagrams follow. This table is kept, as it was, until the areas below are rewritten; where
the two differ, glossary.md is right.

| Word | What it means here |
| --- | --- |
| **Contract** | The business agreement, expressed as code in the application's repository, generated from the workshop material, corrected and approved by the process owner, versioned. Not an OpenAPI file; those are generated from it. |
| **`ehos.yaml`** | The file in a workload's repository saying what it needs from the platform in order to run: data, secrets, capabilities, what it publishes, what it serves. Declares intent, never a grant and never a hostname. Not called a manifest: an OCI image manifest and the application manifest already use that word in this same pipeline. |
| **Application manifest** | The document an application submits to say what it *offers*: its capabilities and its roles, generated from its contracts, never edited by hand. Each environment runs one version of it ([D-32](../adr/0032-application-manifest.md)). Its schema is [manifest.md](../manifest.md) ([D-38](../adr/0038-manifest-schema-and-digest.md)). |
| **Command** | An intention to change something. Declared in the contract, because a command is where a rule is decided and where a fact is born. |
| **Query** | A request for current state. Declared in the contract beside the commands, so reading is granted like acting ([D-73](../adr/0073-a-capability-names-a-command-a-query-or-a-recording.md)); it changes nothing and creates no fact. |
| **Recording** | A fact a person observed rather than decided, such as a visitor arriving, declared in the contract and entered by whoever its declaration names ([D-73](../adr/0073-a-capability-names-a-command-a-query-or-a-recording.md)). |
| **Fact** (event) | Something that already happened, recorded in the application's own log in the same transaction that changed the state. |
| **Capability** | A grantable permission over one command, query, recording or subscription of an application, named `<application>.<name>`. Derived from the declaration, never written by hand ([D-73](../adr/0073-a-capability-names-a-command-a-query-or-a-recording.md)). |
| **Platform capability** | A capability over EHOS itself, named `ehos.<name>`: registering and deploying applications, managing environments, resources, people and role bindings, reading the audit record. Holding one at any scope opens the console's Environments and Resources ([D-82](../adr/0082-only-the-people-who-deploy-and-run-the-platform-see-its-environments-and-resources.md)). |
| **Grant** | A capability given to somebody, for one application, in one environment. Never a global property. A person receives grants through role bindings. |
| **Role** | A named set of capabilities of one application, declared by that application, never authored in the console ([D-31](../adr/0031-roles-and-the-union-credential.md)). EHOS declares its own platform roles the same way. |
| **Role binding** | A principal, a role and a scope: one application in one environment for an application role; the platform, one application, or one application in one environment for a platform role ([D-31](../adr/0031-roles-and-the-union-credential.md)). Never called just a binding. |
| **Credential** | What a principal presents to prove who it is and what its roles grant: a signed token for one application in one environment, which the application checks without asking EHOS, or for EHOS's own API. It lasts ten minutes ([D-33](../adr/0033-credential-format-and-keys.md)). |
| **Principal** | Anything that can act and be held to it: a person, an agent, an application at runtime, a deployment, or a person acting through an application. |
| **Person** | A human EHOS knows by an email address, invited by someone who may, who signs in to the console and to applications through EHOS. Disabled rather than deleted, so the record keeps naming them. |
| **Agent** | A principal a person owns, bound roles like a person, never beyond what its owner holds ([D-37](../adr/0037-principals-share-one-key.md), FM-18). |
| **Process** | One business process, with one contract and one accountable role. Several can live inside one workload. |
| **Workload** | Anything EHOS deploys: a business application, a utility service, or a frontend. Only the first has a contract. |
| **Installation** | One EHOS and everything it runs, for one company: its cluster, its environments and its people ([D-08](../ADR.md#d-08)). `ehosctl` talks to one installation at a time. |
| **Installation administrator** | The person who makes an installation's server and installs and upgrades EHOS on it, with the cloud's, the server's or the cluster's own access rather than with roles in EHOS ([D-79](../adr/0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md), the platform plane of [D-87](../adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)). D-79 and D-87 call this person the operator; the word belongs to EHOS's role below. |
| **Environment** | A part of an installation where applications run with their own data, credentials and policies: production, and from Stage 8 ephemeral ones. A production environment never uses a non-production resource ([D-57](../adr/0057-several-production-environments-and-resources-apart.md)). |
| **Application** | A workload with a contract, registered in EHOS by its application manifest and named as a DNS label (`my-shop`). The same application runs in several environments, one version of its manifest in each. |
| **Deployment** | One image of an application, pinned by digest, put into one environment with one version of its manifest. The cluster refuses one whose image is not pinned ([D-28](../adr/0028-cluster-api.md)), and production is reached by promoting that digest, never by building again ([FM-26](../TESTING.md#environments-and-promotion)). |
| **Resource** | Something real that satisfies a kind of need, such as a PostgreSQL instance, registered in EHOS and serving either production or non-production environments ([D-54](../adr/0054-resources-bindings-and-a-schema-with-two-roles.md)). |
| **Resource binding** | Which resource an environment uses for a kind of need, by default or for one application, from which EHOS gives the application its own schema with an owner and a runtime role ([D-54](../adr/0054-resources-bindings-and-a-schema-with-two-roles.md)). Never called just a binding. |
| **Governance plane** | The EHOS role that serves the console, the API and agents, holds the governance database, signs people in, and writes EHOS's cluster objects. It holds no permission over infrastructure. |
| **Operator** | The EHOS role that reads those objects and produces the cluster's own: namespaces, workloads, addresses, network rules, secrets. It opens no port. Never a person: the person who runs an installation is its installation administrator, and `ehos.platform_operator` is a role a person is bound, called "the platform operator role". |
| **Conformance** | The comparison of what the contract declared against what the log observed. **Drift** is the difference: behaviour that was never declared, or declared behaviour that stopped. |

### Where the pieces physically are

EHOS runs *beside* the client's applications, not underneath them. They are independent workloads
with their own repositories, releases and data, and EHOS never reads their databases. "Beside" is
about data and traffic, not about who starts them: EHOS decides what runs, and the cluster it runs
on starts it (§5.8).

![EHOS runs beside the client's applications: the client's application, with the eh_os_contract library inside it, beside EHOS's governance plane and operator; both use shared services, and Kubernetes runs everything underneath](img/context.svg)

Six blocks. The first two are the client's, the next two are EHOS proper and never share a process
([D-26](../adr/0026-one-image-two-roles.md)), and the last two are what both stand on.

| Block | Runs as | Responsible for | Holds |
| --- | --- | --- | --- |
| A client application | Its own workload: one container, one runtime | Business work under its contract; recording facts; authorizing its own commands and queries | Its tables, event log (which is also its outbox, [D-41](../adr/0041-integration-events-publish-consumes-and-inbox.md)), relay checkpoint, inbox and receipts, in its own schema |
| `eh_os_contract` | A library inside each application | Compiling the contract, writing the log in the state-changing transaction, producing the conformance report, verifying callers' credentials locally | Nothing of its own |
| Governance plane | One EHOS workload in `ehos-system` | Console, API and MCP; the registry of contracts and deployments; people, roles and their bindings; issuing credentials; writing desired state | The governance database (PostgreSQL) |
| Operator | One EHOS workload in `ehos-system`; several copies may run, but a lease lets one act at a time | Translating EHOS objects into the cluster's, reporting actual state back | Nothing; the cluster's objects are the state |
| Shared services | EHOS workloads, or services bound from outside | The stream, data services, the secret backend, the telemetry collector | Each its own; see [Where the state lives](#where-the-state-lives) |
| Kubernetes | Underneath all of it | Starting, addressing, isolating and restarting workloads; converging actual state on desired state | Actual state |

---

# Part 1 · The agreement

**What this area is for.** To turn how a company actually works into an artifact that a machine can
check and a person can approve. The code, the permissions and the evidence all come out of this one
thing.

**Open in this part:** where an approval of a contract version is stored ([G-17](../ADR.md#g-17)).

## 1.1 Where the contract comes from

Almost nothing here is written by hand. A workshop is held with the people who do the work, and what
it produces, transcripts, examples, the rules somebody says out loud, is kept in the repository as
material. The contract is generated from that material. The application is generated from the
contract and the same material ([D-11](../ADR.md#d-11)).

```mermaid
flowchart LR
    W["Workshop with the<br/>people who do the work"] --> M["The material it produced:<br/>transcripts · examples · rules"]
    M --> C["The contract,<br/>generated"]
    C --> OK{"The process owner<br/>corrects and approves"}
    M --> CODE["The application:<br/>structure · decisions ·<br/>interfaces · screens · client"]
    C --> CODE
```

The human job is correcting and approving. That review is the only mandatory gate in the pipeline,
and the one place where somebody who understands the business can catch a contract that is
coherent, compiles, and is wrong ([D-06](../ADR.md#d-06)). A workshop that produces thirty examples and
zero corrections has told you nobody read them.

## 1.2 What the contract declares

It covers what changes things, what happened, and who may read what, and nothing else ([D-40](../adr/0040-queries-in-the-contract-with-scope.md), which supersedes [D-01](../ADR.md#d-01)).

**Commands.** Every way this process can be asked to change something, and which kinds of principal
may issue each ([D-15](../ADR.md#d-15)).

**Facts.** What this process produces when it does change something, in past tense, in the
business's own words. For each published fact, which fields make two arrivals the same occurrence
([D-04](../ADR.md#d-04)).

**Rules, exceptions and expected outcomes.** What must be true before a step is allowed, what happens
when it is not, and who decides. Each rule states itself by example, in the same vocabulary the log
records.

**Dependencies.** What this process needs from other processes and from systems outside the company,
each named after the business fact it provides rather than after the vendor.

**The accountable role.** A role, never a person's name ([D-18](../ADR.md#d-18)).

**Queries.** Every read another system may make: the read model it reads, which kinds of principal
may issue it, and at most one scope field that narrows it to rows, such as a clinic. A read creates
no fact, but who may read which rows is an agreement too. The scope field is compared for equality
with values a role binding carries, and every returned row is checked against them again. A rule
richer than one field stays in the application ([D-40](../adr/0040-queries-in-the-contract-with-scope.md), [G-9](../ADR.md#g-9)).

**Published facts.** A fact reaches another application only through a `publish` declaration:
a versioned name under the application's namespace, a subset of the fact's fields with no personal
field among them, and the fields that make two deliveries the same fact ([D-41](../adr/0041-integration-events-publish-consumes-and-inbox.md)).

## 1.3 What comes out of it

```mermaid
flowchart LR
    C["The contract"] --> G1["Structure and<br/>migrations"]
    C --> G2["The interfaces<br/>other systems read"]
    C --> G3["The client others<br/>call you through"]
    C --> G4["Capabilities and<br/>their refusal tests"]
    C --> G5["The graph and the brief<br/>a stakeholder reads"]
```

Generation is layered ([D-11](../ADR.md#d-11)). Structure comes out the same way every time. The
decisions that need judgement are generated one at a time, each carrying the example approved for it
as its own test. Generated and hand-written code are kept apart, and a generated file is never
edited in place: regenerating from a clean checkout must reproduce what is committed (P-2 in
[TESTING.md](../TESTING.md#a1-the-nine-properties)).

Everything in that picture is a rendering of one artifact ([D-17](../ADR.md#d-17)). The graph a
stakeholder is shown is regenerated from the contract, never adjusted by hand.

The contract earns its keep on the second iteration: it is what lets the platform ask whether what
is running still matches what was agreed, and tell a legitimate change from a drift
([D-05](../ADR.md#d-05)). Generated code cannot answer that about itself.

---

# Part 2 · The application

**What this area is for.** To be the place where business work actually happens, owning its own
meaning, its own rules and its own data, and to produce, as a by-product of doing that work, the
record that Part 6 reads.

**Open in this part:** one principal acting for another across an application boundary
([G-3](../ADR.md#g-3)); how exposure to the outside is enforced ([G-19](../ADR.md#g-19)).

## 2.1 What a workload is

Three kinds, and only one of them carries an agreement ([D-19](../ADR.md#d-19)).

**A business application** implements one or more business processes. It has a contract, it produces
facts, and it owns authoritative data.

**A utility** converts a file, sends mail, reads a scanned document. It produces no business fact, so
there is nothing for a process owner to agree to and no contract to write. It can be written in any
language.

**A frontend** is a workload too, deployed like the others, one per product rather than per process
([D-22](../ADR.md#d-22)). A frontend that serves only the application it ships with may live inside
that application's workload, as its own endpoint; it becomes a workload of its own when it serves
several applications.

The rule that keeps the categories honest: publishing a business fact requires a contract. Serving
requests does not. A utility that starts emitting facts has stopped being a utility.

## 2.2 What it owns, and what it must not touch

An application owns its tables, its event log and its outgoing queue, in its own schema with its own
database user, one of each per workload ([D-02](../ADR.md#d-02)). No application reads another's data
directly. It asks, through a governed entry point, where authorization runs.

Inside one workload, the processes share that schema and that user. Table ownership between them is
a convention, enforced at compile time by the `boundary` library refusing a reference to a sibling's
schema module, and not by the database ([D-02](../ADR.md#d-02) says what that does and does not catch).

## 2.3 How a command runs

```mermaid
sequenceDiagram
    participant U as Person, system or agent
    participant S as Frontend · CLI · MCP
    participant A as The application
    participant DB as Its own database

    U->>S: intent
    S->>A: command + credential + correlation id
    A->>A: verify the credential locally and decide whether this principal may issue this command
    A->>DB: change the state
    A->>DB: record the fact, same transaction
    A-->>U: a receipt of this application's decision
```

The state change and the fact are written together or not at all (P-1). The log is also the
outbox: facts other applications were promised are published from it afterwards, by a relay that
remembers how far it has read (§3.2, [D-41](../adr/0041-integration-events-publish-consumes-and-inbox.md)). If the state changed, the fact exists, and no
crash can leave one without the other.

The receipt is this application's decision, not a promise that anyone downstream accepted it. A
refusal is recorded as carefully as a success: who asked, for what, under which contract version,
and the outcome ([FM-21](../TESTING.md#authority)).

## 2.4 How the pieces inside it talk

One workload usually holds several processes. Intake and Engagement both live inside Delivery: one
artifact, one runtime, one deployment. They are together because they belong to one team and change
together, not because they are one thing ([D-02](../ADR.md#d-02)).

```mermaid
flowchart LR
    subgraph W["One workload: Delivery"]
        direction TB
        A["Engagement"] -->|"its governed entry point,<br/>separate transaction"| B["Intake"]
        A -. "never reads directly" .-x T[("Intake's tables")]
        B --- T
    end
```

**A sibling is reached the same way a stranger is.** Engagement issues a command or a query at
Intake's own entry point, where the authorization check runs. Inside one runtime that is a function
call; across workloads it is the same call made by the generated client over the network
([D-12](../ADR.md#d-12)). The calling code does not know which, so moving Intake into its own image
later is a configuration change.

**That call does not join the caller's transaction.** In one runtime sharing one database
connection, joining it is the default, and the default is refused: rolling the caller back leaves
the sibling's committed command in place (P-3).

**Not everything that happens inside needs to leave.** A process records its own facts as it works;
most concern nobody else. Notifying another process in the same runtime is a different mechanism
from publishing a durable fact to the rest of the company (§3.2), and only the second is an
interface.

## 2.5 How it is reached

An application exposes its own API and, usually, its own frontend. Both live at addresses EHOS
assigned; a team does not arrange its own.

### What listens

Only what opens a port is reachable at all. Processes inside a workload reach each other by function
call (§2.4), so most never listen on the network. What listens is whatever starts a server, typically
one endpoint for the API and one for the frontend.

```mermaid
flowchart LR
    subgraph W["One workload: Payroll · one runtime"]
        direction TB
        CORE["Processes<br/>no port"]
        API["API endpoint"]
        WEB["Frontend endpoint"]
        API --> CORE
        WEB --> CORE
    end
    OUT["People and systems<br/>outside"] -->|"only if EHOS exposes it"| WEB
    OUT -->|"only if EHOS exposes it"| API
    DEL["Delivery"] -->|"only with a grant"| API
```

### Who decides reachability

Four layers, and only the first two belong to the team:

| Layer | Decided by | Decides |
| --- | --- | --- |
| The code | The developer | Which endpoints start, on which port. The port comes from the environment, not the code |
| `ehos.yaml` | The developer | What the workload serves and which of it is meant to be public (§5.1). Intent, not a decision |
| Address inside the installation | EHOS | A stable name per served port, handed to dependants as a binding |
| Exposure and callers | EHOS | Whether a port is reachable from outside and under which domain; which workloads may connect to it, derived from grants |

Asking to be public is not being public, for the same reason asking for a permission is not having
it (§4.2). Two things are never reachable from outside: the runtime's own clustering port, because
distribution never crosses a workload ([D-02](../ADR.md#d-02)), and the health and metrics endpoints,
which only the platform reads. EHOS's own health endpoints already follow this: they are served on a
port the Service and the Ingress do not carry, so the probes reach them and nothing else does.

How EHOS enforces the fourth layer is not yet a mechanism ([G-19](../ADR.md#g-19)). §5.8 proposes an
entry-point route generated from the registry; nothing enforces it today.

### Calling a command from the terminal

Declared commands are also callable directly, from Stage 7 on:

```bash
ehosctl login                                   # establishes who you are
ehosctl roles                                   # the roles bound to you, and where
ehosctl app sales win_opportunity <payload>
```

This reaches the same command a screen would issue, with the same authorization behind it, because
the CLI, the MCP server and the frontend all consume the one generated client ([D-12](../ADR.md#d-12)).
That is what lets a company hand a process to a supplier and still drive it from its own systems.

### Who is calling

Identity is established by signing in, never by a flag. `ehosctl login` obtains a short-lived
credential from EHOS, and every later call carries it; §4.1 says what the credential is and how an
application checks it without asking EHOS. A parameter that asserted an identity would let anyone
who can type claim to be anyone.

Nothing is chosen per call either. The credential for one application in one environment carries
every capability of every role bound to the caller there, and its subject is the person who signed
in ([D-31](../adr/0031-roles-and-the-union-credential.md)). `ehosctl roles` shows what that is. Asking
for a credential for an application and environment where no role bound to the caller grants
anything, or on behalf of an agent the caller does not own, is refused and recorded, exactly as calling a command without the capability is
([FM-16](../TESTING.md#authority)).

Machines never sign in. CI authenticates as its own deployment identity, and a running application
acts as itself. Neither credential is designed yet: [D-23](../ADR.md#d-23) proposes projected
service-account tokens for runtime identity ([G-2](../ADR.md#g-2)), and deployment identity has no
record. What is fixed is that the same command issued from a laptop, from a pipeline and from a
customer's own system carries three different principals by construction, so the record can say
which of them did it.

---

# Part 3 · The system of applications

**What this area is for.** To let several applications make one company's operating system, without
any of them becoming the owner of everybody else's meaning.

**Open in this part:** what carries a published fact between two containers in v1, which decides
how the enforcement point of [D-41](../adr/0041-integration-events-publish-consumes-and-inbox.md) is built ([G-16](../ADR.md#g-16)); duplicate ownership of a business fact is surfaced, not decided
([G-10](../ADR.md#g-10)).

## 3.1 Three ways things talk

Everything that crosses a boundary is one of three things, each with its own transport.

```mermaid
flowchart LR
    C["A command:<br/>do this"] --> C1["One named receiver.<br/>May be refused."]
    E["A fact:<br/>this happened"] --> E1["No named receiver.<br/>Cannot be refused —<br/>it already happened."]
    Q["A query:<br/>what is true now"] --> Q1["One named receiver.<br/>Changes nothing."]
```

Commands and queries go straight to the application that owns the thing, because they have a
recipient and expect an answer. Facts go onto the stream, because the publisher should not have to
know who cares. A fact says something changed; if you need the current state, you ask the owner.

## 3.2 How a fact crosses a boundary

```mermaid
sequenceDiagram
    participant P as Sales
    participant Q as Sales' event log
    participant ST as The stream
    participant D as Delivery

    P->>Q: written with the state change
    Q->>ST: published afterwards, by a relay, if a publish declares it
    ST->>D: delivered if Delivery holds the subscription, possibly more than once
    D->>D: seen this one before? (inbox)
    D->>D: its own rules decide whether to accept
```

Two logs, two jobs ([D-03](../ADR.md#d-03)). The application's own log holds every fact the process
produces and is what conformance reads. The stream holds only the subset other applications were
promised, and is what one application reacting to another reads. Only that subset crosses, because
every published fact is an interface someone can depend on.

On the receiving side, an inbox is a table of facts already processed, so a fact that arrives a
second time is recognised and does nothing. The inbox row, the reaction and the fact the reaction
produces commit together, and a foreign fact never enters the receiver's own log. That fact names
the message as its cause and keeps its correlation, which is how a run across two applications is
followed ([D-41](../adr/0041-integration-events-publish-consumes-and-inbox.md), [G-14](../ADR.md#g-14)).

EHOS registers both sides. The application manifest lists what an application publishes and what
it consumes, field by field. Activating a version is refused if a consumer in force would lose a
field it reads, or a name it reads would stop being published ([C-3](../ADR.md#c-3), [C-4](../ADR.md#c-4)).

A published fact carries enough for the receiver to react without calling back, and no more. What
crosses is a copy of something that already happened, never a request. Delivery cannot refuse a fact
or send it back; it can only decide what to do about it, under its own rules.

## 3.3 What carries the facts

The target is a durable broker. The seam is `EhOsContract.Bus`: publish a batch with ids, subscribe
a named durable consumer, acknowledge. Inside one deployment unit the relay reads the log and
delivers in-process. What carries a fact between two containers in v1 is open ([G-16](../ADR.md#g-16)).
Whatever it is, it runs beside the applications, never in the governance plane (P-7)
([D-03](../ADR.md#d-03), [D-41](../adr/0041-integration-events-publish-consumes-and-inbox.md), [seams](#what-must-stay-replaceable)).
Everything below is what an application is written against in both cases.

**Durable.** A consumer that was down for an hour receives what it missed. Subscriptions are
long-lived and remember their position, so restarting a consumer resumes it.

**A broker.** The publisher does not know who is listening. Adding a fourth listener to
`sales.opportunity_won.v1` is not a change to Sales.

**A fact arrives at least once** ([D-04](../ADR.md#d-04)). It can arrive twice, so the contract
declares which fields make two arrivals the same occurrence, and the consumer's inbox makes the
second a no-op ([FM-04](../TESTING.md#between-applications), [FM-08](../TESTING.md#between-applications)).

**Order is per thing, not global.** Facts about one invoice arrive in order; facts about different
invoices have no relationship worth relying on. A process that depends on sequence says so as
allowed transitions between states.

**Isolation is per environment.** Each environment has its own space on the stream, its own
credentials and its own subscriptions, so a workload in an ephemeral environment cannot subscribe to
production facts or publish into them ([FM-22](../TESTING.md#environments-and-promotion)). This is the
mechanism behind §5.3.

**Retention is a policy, not an archive.** The stream holds facts long enough for consumers to catch
up and for an operator to look. Historical and current data come from the application that owns
them.

## 3.4 Dependencies and versions

Every dependency is declared and every deployment is recorded, so the platform knows the shape of the
system without anyone drawing it: who publishes what, who reads it, and which versions are live
where. The dependency graph is derived from those two sources and recomputed, never maintained by
hand.

A breaking change is not forbidden, it is made visible. Two versions of a fact can be published side
by side while the applications that read it migrate, and the old one is withdrawn when nobody reads
it any more.

## 3.5 What collides, and when it is caught

Five classes ([C-1](../ADR.md#c-1) to [C-5](../ADR.md#c-5)), in increasing order of how hard they are to
see:

| Collision | Detectable from | Blocks |
| --- | --- | --- |
| Two applications claim the same name for a fact or a route | Declarations alone | Deployment |
| An application declares something in another's namespace | Declarations plus who is asking | Deployment |
| A sender stops emitting a field a declared reader uses | The dependency graph | Deployment |
| A reader is still on the old version while only the new one is produced | The graph plus what is actually deployed | Deployment |
| Two contexts both claim to own the same business fact, meaning different things by it | Not mechanically; the platform surfaces the pair and a person decides | Nothing ([G-10](../ADR.md#g-10)) |

Catching the first four is the reason contracts are registered centrally at all. The check runs at
verification and again at promotion, because what is in force differs between environments (§5.5).

---

# Part 4 · Authority

**What this area is for.** So that people, systems and agents can all act on the same operations,
every action is one the company chose to allow, and all of it can be accounted for afterwards.

**Open in this part:** runtime identity of a workload ([G-2](../ADR.md#g-2)); a person acting through
an application across a boundary ([G-3](../ADR.md#g-3)); the path by which a revoked grant reaches a
running workload, and how long a stale grant may be honoured ([G-20](../ADR.md#g-20),
[FM-20](../TESTING.md#authority)); the transport that enforces subscription grants between containers
in v1 ([G-16](../ADR.md#g-16)); read rules richer than one scope field ([G-9](../ADR.md#g-9)).

## 4.1 Who can act

```mermaid
flowchart LR
    subgraph P["Five kinds of principal"]
        direction TB
        P1["A person"]
        P2["An agent"]
        P3["An application at runtime"]
        P4["A deployment"]
        P5["A person acting<br/>through an application"]
    end

    DECL["A declared command"] -->|derives| CAP["A capability"]
    CAP --> GR["A grant:<br/>this application ·<br/>this environment ·<br/>this capability"]

    P --> DEC{"One authorization<br/>decision"}
    GR --> DEC
    DEC --> ACT["Allowed, or refused —<br/>both recorded"]
```

Five kinds, one authorization path ([D-07](../ADR.md#d-07)). They are deliberately separate
identities: a deployment credential must never be usable as a runtime credential, or an application
that gets compromised could deploy a new version of itself ([FM-17](../TESTING.md#authority)).

**EHOS is the issuer** ([D-24](../adr/0024-identity-issued-by-ehos.md)). People sign in to EHOS.
A person receives capabilities through **role bindings**: a role is a named set of an application's
capabilities, shipped by that application, and a binding gives it to a principal in one application
and one environment ([D-31](../adr/0031-roles-and-the-union-credential.md)). EHOS governs itself the
same way, with platform capabilities and roles of its own. A credential is a short-lived token signed
with an asymmetric key, carrying a key identifier so keys rotate, with the principal as its subject,
one application in one environment as its audience, and the union of the capabilities bound there. EHOS publishes
its public keys at a well-known address, and an application verifies a token against them locally,
through a package of `ehos-contract`, which the engine asks before it runs each command or query
that carries a credential, and which records each decision about a credential that verifies in the
application's own schema
([D-34](../adr/0034-verifier-in-ehos-contract.md), as amended by
[D-43](../adr/0043-verifier-as-built-authorizes-in-the-engine.md)), so no request waits on EHOS. A
person reaches an application's pages through EHOS too: the workload serving them is an OpenID
Connect client of EHOS, gets the same credential, one for each application it calls, and renews it
behind the session with a refresh token that EHOS decides again from the bindings in force
([D-64](../adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md)). A
client's own identity provider, when it arrives, sits upstream of EHOS's sign-in and changes nothing
about tokens. Agents and applications have identity records of their own and never sign in.

## 4.2 Capabilities and grants

A capability is never written by hand. It comes from a declared command ([D-15](../ADR.md#d-15)), so
the list of everything an application could do is finite, enumerable, and can be printed for a
process owner to approve.

An application declares what it needs; the platform decides whether to grant it, per environment
([D-10](../ADR.md#d-10)). Permission on staging is not permission on production. A release that asks
for more than the last one waits until somebody approves the difference ([FM-06](../TESTING.md#between-applications),
P-6).

## 4.3 Agents

An agent is a principal like any other: its own credential, its own grants, and those may never
exceed its owner's. The excess is refused when the grant is created, not when it is used
([FM-18](../TESTING.md#authority)).

Permissions answer whether an action was allowed. They cannot catch an agent that did seven
permitted things and left the process broken; that is Part 6's job, and it does not care whether the
actor was a person.

Something that does what it was told on a schedule is not an agent. That is a command the application
issues, and it needs no identity of its own. An agent is something that decides what to do.

## 4.4 Where a permission actually stops something

A grant is a decision recorded in one place and enforced in several. A grant that cannot be turned
into a refusal somewhere is a catalogue entry, not a control. The table lists every place a refusal
happens, and whether that place exists yet.

| Enforcement point | Refuses | State |
| --- | --- | --- |
| The command entry point, inside the application | A command from a principal without the capability | Built: `eh_os_contract_auth` in the application, with a row per decision about a credential that verifies ([D-43](../adr/0043-verifier-as-built-authorizes-in-the-engine.md)); proven by Stage 4's closing test |
| The query entry point, inside the application | A query without the capability, or for a scope value the credential does not carry; a returned row outside those values | Designed ([D-40](../adr/0040-queries-in-the-contract-with-scope.md)); after Stage 4 |
| The transport adapter | Delivery to a consumer whose application holds no subscription grant in that environment | Designed ([D-41](../adr/0041-integration-events-publish-consumes-and-inbox.md)); the transport between containers is open ([G-16](../ADR.md#g-16)) |
| The database role | A read of another schema | Built: each application's schema has an owner role that migrates and a runtime role that reads and writes, neither reaching another schema's rows ([D-54](../adr/0054-resources-bindings-and-a-schema-with-two-roles.md), [D-63](../adr/0063-schema-names-carry-ehos-and-fit-when-chosen.md)); proven by `test/cluster/binding_test.exs` (P-3). Every role may still read the catalogue: other schemas' names, definitions and size statistics |
| The scope of a secret | A workload resolving a name it has no binding for | Designed; Stage 8 |
| Admission, when a workload is deployed | An image from outside the allowed registry, a tag instead of a digest, anything privileged | Built: `EhosDeployment` takes an image by digest only ([D-28](../adr/0028-cluster-api.md)), the admission policy `ehos-environment-images` admits in an environment only pods pinned by digest from an allowed registry, whoever creates them, and Pod Security `restricted` refuses anything privileged ([D-55](../adr/0055-operator-realises-environments-and-deployments.md)) |
| The network | A caller reaching a callee without a grant | Partly built: each environment denies everything by default and admits all traffic inside itself, DNS, the ingress controller to an application's entries, every pod's egress to the ingress controller's TLS port, through which it reaches any address the ingress controller serves, every pod's egress to the log collector's OTLP port when the installation collects logs ([D-93](../adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md)), and an application's pods to its database ([D-55](../adr/0055-operator-realises-environments-and-deployments.md), [D-54](../adr/0054-resources-bindings-and-a-schema-with-two-roles.md)). Nothing refuses one application calling another without a grant: that comes with the second application |

Admission is the cluster's gate: a check every object passes before it is stored, so a refused
object never existed. A digest is the fingerprint of an image's exact contents; a tag is a movable
name for one.

A fact is never authorized: it already happened. Preventing it means refusing the command.
Controlling who sees it means the subscription, or dropping the field from the fact altogether.

**The workload is the trust boundary**: its own artifact, its own runtime, its own credentials, its
own schema and user. Boundaries between processes *inside* one workload are a modularity mechanism
the compiler enforces, not a security one. Code sharing a runtime is one trust domain, which is why
the categories in §2.1 matter and why a split has triggers ([D-02](../ADR.md#d-02)).

---

# Part 5 · Operation

**What this area is for.** To get a workload running somewhere real, with what it needs, without
anyone handing it a production password, and then to change it, move it and end it without
surprises.

**Open in this part:** egress control ([G-1](../ADR.md#g-1)); the mechanism behind exposure
([G-19](../ADR.md#g-19)); reconciliation after the governance plane returns
([G-20](../ADR.md#g-20), [FM-12](../TESTING.md#outages)); authenticating outward to a client's own
systems ([G-13](../ADR.md#g-13)).

## 5.1 What a workload asks for

Every workload carries an `ehos.yaml`: a short declaration of what it needs in order to run. It is
the second declaration in the system and answers a different question than the contract. The contract
is the business agreement and belongs to the process owner. `ehos.yaml` is runtime intent and belongs
to whoever builds the workload. EHOS reads and validates it from Stage 5
([D-51](../adr/0051-ehos-yaml-is-defined-by-ehos.md)).

```yaml
# ehos.yaml
app: delivery

needs:
  database: postgres >= 16
  secrets:
    - name: smtp_password
    - name: payment_api_key
      version: 4
  capabilities:
    required: [sales.opportunity.read]
    optional: [sales.account.read]

publishes:
  - delivery.engagement_started.v1

serves:
  - name: api
    port: 4000
    public: false        # reachable by granted workloads only
  - name: web
    port: 4001
    public: true         # asks to be exposed; EHOS decides whether and where
health:
  ready: /health/ready
  live: /health/live
```

*Decided on 29 September 2026 ([D-51](../adr/0051-ehos-yaml-is-defined-by-ehos.md),
[D-52](../adr/0052-one-manifest-generated-at-deploy-offers-and-needs.md)):* the example above is the
target, and its format has one definition, the JSON Schema `ehos.yaml/v1` EHOS publishes. Version 1
holds what Stage 5 acts on: `needs.database`, `serves` and `health`. It has no `app`, since the
name is the domain's (a project with several domains names which one, as `application`), and no
`publishes` or capabilities, which the contract already says. One image has one `ehos.yaml`, however
many OTP applications it runs; each endpoint that listens is one entry in `serves`. At
deploy, `eh-os-contract` extends the file with what the contracts offer into the application
manifest, keeping every key the developer wrote, and the console checks both. The format is
explained field by field in [ehos-yaml.md](../ehos-yaml.md), which nothing else restates.

Notice what is absent: no host, no vendor, no connection string, no password, and no claim that any
of it has been granted. **The developer declares intent, EHOS decides policy, the runtime makes it
so.**

`serves` is what makes a workload reachable at all: each entry becomes an address inside the
installation, and `public` is a request to be exposed outside it, which EHOS may refuse (§2.5). A
port the workload opens but does not declare gets no address. `health` is what the runtime checks
before a workload receives traffic, and what verification waits on before activation
([D-16](../ADR.md#d-16)).

**Secrets are named here and never carried here.** `ehos.yaml` is a public file. EHOS holds the
name, the scope and a reference to wherever the value lives: a secret manager, a vault, an encrypted
store on the client's own hardware. Neither EHOS nor the image holds the value. Before a workload
starts, EHOS resolves the names it is entitled to and hands the values to the runtime; a workload
receives only those it has both a binding and a permission for.

A secret is scoped by organization, environment, application and name, so production's
`smtp_password` and staging's are two different secrets that share a spelling
([FM-23](../TESTING.md#environments-and-promotion)). Rotating one creates a new version rather than
overwriting the old, so a workload pinned to the previous version keeps running while the change is
rolled out ([FM-25](../TESTING.md#environments-and-promotion)); pinning makes rotation an explicit change
to `ehos.yaml` that travels the normal path. After a value is set, no principal, with any
permission, reads it back through the console, the CLI or the API. They see that it is configured,
which version is current and when it was last rotated ([FM-24](../TESTING.md#environments-and-promotion)).

## 5.2 Environments, and what satisfies a need

An environment is a whole separate instance of the platform, not a flag: its own data, its own
credentials, its own policies. In the cluster it is an `EhosEnvironment` object whose type is
`production` or `ephemeral` ([D-28](../adr/0028-cluster-api.md)); a long-lived non-production type is
added to the schema when a stage needs it, not before.

```mermaid
flowchart TB
    subgraph E["Three kinds. Production and ephemeral are enough to start"]
        direction LR
        P["Production<br/>never expires"]
        S["Staging or UAT<br/>long-lived, optional"]
        T["Ephemeral<br/>expires on a timer"]
    end

    NEED["What ehos.yaml asks for"] --> BIND{"EHOS binds each need<br/>to something real,<br/>per environment"}
    BIND --> P
    BIND --> S
    BIND --> T

    INH["A new environment inherits:<br/>which applications, what they need,<br/>what they may do"] -.-> T
    NO["and never inherits:<br/>production data · production secrets ·<br/>live credentials"] -. blocked .-> T
```

The same code runs on a laptop, on-premises and in a data centre because none of the answers are in
the code. A shared database here, the client's own server there, a mock in a throwaway environment.

Production is separated by resources, not only by permissions ([D-08](../ADR.md#d-08)): its data
services run on their own instance, because a developer creates an environment with one command and
no review, and a bulk import there must not compete with the company's real work for the same
machine.

## 5.3 Which other applications are in an environment

Sales and Delivery are connected, so an environment holding a Delivery candidate has to hold some
Sales too. An environment is a **set of versions**, not a pointer to anything. It says which Sales it
has, one of three ways ([D-16](../ADR.md#d-16)).

```mermaid
flowchart LR
    NEED["Delivery needs Sales"] --> CH{"What this environment<br/>was given"}
    CH --> M["A mock generated<br/>from Sales' contract"]
    CH --> R["The real Sales artifact,<br/>at a version you choose"]
    CH --> O["A pointer to another<br/>environment"]
    PROD[("Production")] -. "never a default,<br/>never for anything that writes" .-> O
```

**A mock** is the fast default. It is generated from Sales' contract, so it has the right shapes and
the right facts, and it needs no data and no Sales team. It will also accept something the real Sales
would refuse, because a contract describes the shape of an exchange and not the whole of somebody's
business rules. Good for building, not for believing.

**The real artifact** is the deliberate upgrade: run the Sales image that production is running,
inside this environment, with this environment's own data. This is the usual choice for an
environment somebody is about to promote out of.

**A pointer to another environment** is for debugging a specific integration, and it is never silent.
Pointing at production is never a default, and never acceptable for anything that writes.

That last rule is enforced, not requested. These systems are joined by facts and not only by calls,
and a Sales candidate that published `sales.opportunity_won.v1` into the production stream would
start a real engagement and send real email to a real customer. So every environment gets its own
stream namespace, its own identities and its own bindings (§3.3), and a test cannot reach the real
one even by accident. A developer's laptop is another environment with a local provider.

**The version set is also what a check means.** A Delivery candidate that passed against Sales `v2`
has proved nothing about production, where Sales may still be publishing `v1` alongside it. The
collision check therefore runs again at promotion ([FM-27](../TESTING.md#environments-and-promotion)).

## 5.4 What the platform already provides

A team building Sales should be working on how the company sells, not on a user directory, a message
queue and a tracing pipeline. EHOS runs those once and every workload uses them, in three different
ways.

```mermaid
flowchart TB
    APP["A workload"]

    subgraph BIND["Bound to it, per environment"]
        direction LR
        D1["A database"]
        D2["A cache"]
        D3["Object storage"]
        D4["Search"]
        D5["Mail"]
    end

    subgraph GOV["Used through a grant"]
        direction LR
        G1["Identity:<br/>people and service accounts"]
        G2["The stream:<br/>publish and subscribe"]
        G3["Secrets"]
        G4["Models"]
        G5["External systems"]
    end

    subgraph STD["Joined by an open standard"]
        direction LR
        S1["Telemetry collector"]
    end

    APP --> BIND
    APP --> GOV
    APP -. emits .-> STD
```

**Infrastructure is asked for by kind and bound per environment.** `ehos.yaml` says a database, a
cache, somewhere to put files. It never says which server, which vendor or which region; what
satisfies it is an environment's decision (§5.2). A provider that cannot supply a kind a workload
asks for means the deployment is refused rather than discovered broken at boot
([FM-28](../TESTING.md#environments-and-promotion)).

**Platform capabilities are used through a grant, like anything else.** An application does not
build its own login, user directory or service accounts; it asks the platform who is calling
(§4.1). The secret manager, the stream, access to models and access to external systems work the
same way: a capability the application requests and an administrator grants, so revoking it stops
the application using it.

**Telemetry is joined rather than called.** EHOS runs a collector and every workload emits to it over
an open standard, with the platform injecting the attributes that tie a trace to an application, a
deployment and an environment. No workload needs an EHOS library to take part; a service written in
Go or Python participates in the same picture as an Elixir one.

Underneath all three: **a shared service is bound, never hardcoded.** That is what lets the same
workload run against a container on somebody's laptop, a client's own server and a managed service in
a data centre without a line of it changing.

## 5.5 How a change reaches production

A workload reaches a server as a container image: built, pushed to a registry, pulled by the machine
that runs it. Three properties of that chain hold.

**CI builds it, not a laptop.** CI builds from one commit and submits as the deployment identity
(§2.5), so every image in production traces back to a commit and a principal. EHOS's own image is
built this way today.

**The registry is private.** An image goes to a registry the client controls or trusts, a cloud
registry or one on the client's own premises when the servers have no route to the internet, and the
cluster holds the credential to pull from it. Which registry is an environment's binding, not
something the workload names.

**It is pulled by digest, never by tag.** A tag can be moved to point at different contents; a digest
cannot. EHOS records the digest when the candidate is verified, and the trial, the approval and the
activation all refer to it. The cluster's API server rejects an `EhosDeployment` whose image is not
pinned by digest before any EHOS code sees it ([D-28](../adr/0028-cluster-api.md)), and promotion moves
a digest, not a version ([FM-26](../TESTING.md#environments-and-promotion)).

```mermaid
flowchart LR
    COMMIT["A commit"] --> CI["CI builds<br/>as the deployment identity"]
    CI --> REG[("Private registry<br/>payroll@sha256:…")]
    CI --> E["EHOS records<br/>the digest"]
    E --> EPH["Ephemeral environment<br/>pulls that digest"]
    EPH --> APR{"Approved"}
    APR --> PROD["Production<br/>pulls the same digest"]
    REG -.-> EPH
    REG -.-> PROD
```

The whole path, from submission to production ([D-16](../ADR.md#d-16)):

```mermaid
sequenceDiagram
    participant DEV as Developer
    participant CLI as ehosctl
    participant E as EHOS
    participant EPH as Ephemeral environment
    participant PROD as Production

    DEV->>CLI: ehosctl verify
    CLI->>CLI: compile · generate · check against its own contract
    CLI->>E: result + artifact digest + contracts + ehos.yaml
    E->>E: does it ask for more than it may have?
    E->>E: does it collide with anything already in force?
    E->>EPH: start it, with a time limit
    EPH-->>E: the running instance reports its specification digests
    EPH-->>DEV: a link to the running application
    DEV->>E: it works — promote it
    E->>E: the accountable role approves this contract version
    E->>PROD: activate the same artifact, by digest
```

Verification is in two stages, and neither can do the other's job. **The project checks itself**:
one command compiles the code, generates the interfaces and asks whether the project is coherent with
its own contract. **The platform checks it against everything else**: whether it asks for more
authority than it may have, whether its surfaces collide with anything already in force (§3.5), and
whether the running instance serves the interfaces that were submitted for it. The last check works
because a running application serves its own generated specifications at an endpoint, and EHOS
compares what the instance reports with the digest recorded at build. An instance that disagrees is
not activated.

Nothing is ever verified in production. A candidate starts in an ephemeral environment with a short
life, and EHOS hands back a link, so trying it and verifying it are the same event. Migrations run
after verification and before activation, in the target environment, and are written so that the old
and the new code both run against the schema during the change (expand first, contract later), since
a migration that passed on seeded data can still fail on production volume.

**Production is reached by promotion, not by deployment.** Promotion is where the accountable role
approves the changed contract version, having watched it run, and where an expanded set of
permissions gets its separate approval. The collision check runs again. For a deployment, the
approval is stored in the promotion itself, a record of its own approved by the application's process
owner ([D-105](../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)); for a contract version it is still open ([G-17](../ADR.md#g-17)).

In the cluster, a deployment is an `EhosDeployment` naming an application, an environment and an
image digest; the governance plane writes its spec and the operator writes its status
([D-28](../adr/0028-cluster-api.md)).

## 5.6 Changing it, and ending it

A new version travels the same path as the first one. The old version is not deleted: it is what
tells legitimate history apart from drift, so a run from March is still judged against the contract
version that was in force in March.

Ending an application is a decision with consequences the platform can show: who still depends on it,
what work is in flight, and what data has to outlive it. The record of what happened stays readable
after the software that produced it is gone.

Taking an application to another company is a fork, not a configuration ([D-20](../ADR.md#d-20)). The
model and the code are pulled, reworked for that company's language and rules, and installed.

## 5.7 How the platform itself is operated

`ehosctl` is to EHOS what `gcloud` is to a cloud, and the console does the same things through a
browser. Both go through the EHOS API, which is also open to a customer's own systems and to agents
through MCP. None of them has a private path: whatever the console can do, the CLI can do, and an
agent reaches the same decision a person does (P-4).

`ehosctl` is also the installation administrator's tool, and each of its commands belongs to one of two planes
([D-87](../adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)).
The governed plane acts only as the person who signed in, through the API above, and
reaching an application's database or port belongs to it: EHOS decides and records it. The platform
plane (making the server, installing and upgrading EHOS) acts with a cloud account, an SSH key or a
kubeconfig, works while EHOS is down, and never reaches an application's data.

One installation holds one company ([D-08](../ADR.md#d-08)), many projects and many processes, and
most are not reachable from outside at all. EHOS decides which workloads are exposed and at what
address, so "where does Sales live" is a platform answer rather than something each team arranges
for itself.

## 5.8 Where it physically runs

Everything above says what EHOS decides. Something still has to start containers, give them
addresses, keep them alive and stop them talking to what they may not reach. EHOS runs on
Kubernetes, k3s on a client's own servers or a managed cluster in a cloud, and acts as an operator
on it ([D-23](../ADR.md#d-23)). Locally and in CI the cluster is k3d running the pinned k3s image
([D-27](../adr/0027-local-toolchain-and-cluster.md)).

### The cluster's one idea

Kubernetes converges on desired state. It is told what the world should look like and removes the
difference between that and what is running, over and over. A crashed copy is replaced, a failed
machine's work moves elsewhere, a new version replaces the old one copy by copy, and a manual change
is undone on the next pass. This loop is the mechanism behind [G-20](../ADR.md#g-20); what is still open
there is what a workload must be given at start to survive without the governance plane, and how the
two reconcile when it returns.

### EHOS's three objects

Kubernetes lets a program teach it new kinds of object. EHOS teaches it three, in API group
`ehos.empowered.house`, version `v1alpha1`, all kept in one namespace, `ehos-system`, and all in the
`ehos` category so `kubectl get ehos` lists them ([D-28](../adr/0028-cluster-api.md)). A namespace is
the cluster's unit of separation: its own names, quotas and network rules.

| Object | Spec, written by the governance plane | Status, written by the operator |
| --- | --- | --- |
| `EhosEnvironment` | `type`: `production` or `ephemeral` | `observedGeneration`; conditions |
| `EhosApplication` | `displayName` | `observedGeneration`; conditions |
| `EhosDeployment` | `application`, `environment`, `image` (digest required by the schema) | `observedGeneration`; conditions |

Spec and status are separate permissions, so intent and observation cannot be confused. Conditions
follow the Kubernetes convention: `type`, `status` of `True`, `False` or `Unknown`, `reason`,
`message`, `lastTransitionTime`. Fields are added when a stage needs them, never in advance. The
definitions live in code (`Ehos.Cluster`) and the YAML the distribution installs is generated from
them; CI fails when the two differ.

```mermaid
flowchart LR
    GOV["Governance plane<br/>writes spec: EhosEnvironment ·<br/>EhosApplication · EhosDeployment"] --> OBJ[("EHOS objects<br/>in ehos-system")]
    OBJ --> OP["Operator<br/>translates"]
    OP --> K["Namespaces · workloads · addresses ·<br/>network rules · secrets · entry points"]
    K --> RUN["The cluster runs them<br/>and keeps them running"]
    RUN -. actual state .-> OP
    OP -. writes status .-> OBJ
    OBJ -. reads status .-> GOV
```

### What the operator makes of each concept

| EHOS concept | What the operator makes of it | State |
| --- | --- | --- |
| Environment | A namespace, with a resource quota. An ephemeral one carries its expiry and is removed when it runs out | Realised: `ehos-env-<name>`, Pod Security `restricted`, a quota, limits and default-deny network rules ([D-55](../adr/0055-operator-realises-environments-and-deployments.md)); removed with its object ([D-58](../adr/0058-a-removed-environment-keeps-its-row-and-frees-its-name.md)). An ephemeral one belongs to an application, expires, and is taken down whole, its data dropped by the operator ([D-98](../adr/0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md), [D-100](../adr/0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md)) |
| Workload | A workload with a fixed number of copies, pinned to the verified digest, with readiness checks from `ehos.yaml` ([D-16](../ADR.md#d-16)) | Realised: a `Deployment` of the image by digest, probed on its health port, migrating as the schema's owner before it starts, with D-56's variables; the last available spec put back when a rollout stalls, and a change made by hand undone ([D-55](../adr/0055-operator-realises-environments-and-deployments.md), [D-56](../adr/0056-what-a-workload-is-given-at-start.md), [D-65](../adr/0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md)) |
| Its address | A stable in-cluster name, handed to dependants as a binding. No workload knows it runs on Kubernetes | Realised: a `Service` per entry, and for a public one an `Ingress` at `<application>.<environment>.<domain>` with its own certificate ([D-55](../adr/0055-operator-realises-environments-and-deployments.md), [D-62](../adr/0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md)) |
| Isolation between environments | Network rules that deny everything by default and allow traffic only inside the environment | Realised, but for the ingress controller: a pod may reach any address it serves, another environment's included, through it ([D-55](../adr/0055-operator-realises-environments-and-deployments.md)) |
| A grant to call another application | A network rule allowing exactly that caller to reach exactly that callee | With the second application; Stage 5 has one |
| Exposure to the outside | An entry-point route generated from the registry, with its certificate | Proposed ([G-19](../ADR.md#g-19)) |
| Outbound traffic | Egress rules derived from the declared external dependencies. Rules by domain name need a network layer that supports them | Proposed ([G-1](../ADR.md#g-1)) |
| Runtime identity | A short-lived, audience-bound workload token that the callee verifies locally against the cluster's published keys | Proposed ([G-2](../ADR.md#g-2)) |
| Secrets | A secret in the environment's namespace, filled from the configured backend. EHOS keeps the name, scope and reference (§5.1) | The backend is realised: OpenBao in `ehos-system`, which the governance plane may only write and the operator only read ([D-99](../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)). Filling the namespace's Secret from it is Stage 8's step 3 |
| A database need | A schema and a user on the production or the non-production instance ([D-08](../ADR.md#d-08)), injected as a binding | Realised: the schema `ehos_<application>_<environment>` with two roles, on the resource bound in the environment ([D-54](../adr/0054-resources-bindings-and-a-schema-with-two-roles.md), [D-63](../adr/0063-schema-names-carry-ehos-and-fit-when-chosen.md)) |

*Decided for Stage 5:* how the operator realises these rows, and what it may touch, is
[D-55](../adr/0055-operator-realises-environments-and-deployments.md); the database need is bound per environment to a
resource EHOS registers, where it gets a schema `ehos_<application>_<environment>` with an owner
role and a runtime role ([D-54](../adr/0054-resources-bindings-and-a-schema-with-two-roles.md),
[D-63](../adr/0063-schema-names-carry-ehos-and-fit-when-chosen.md)), and a resource
serves production or non-production, never both
([D-57](../adr/0057-several-production-environments-and-resources-apart.md)); what a workload receives at start is
[D-56](../adr/0056-what-a-workload-is-given-at-start.md).

### One image, two roles

The governance plane and the operator are one Mix project and one image
([D-26](../adr/0026-one-image-two-roles.md)). The release starts one supervision tree or the other,
chosen by the `EHOS_ROLE` variable, never both; in production the variable is required. The
distribution runs them as two workloads with different service accounts, the identities a workload
has inside the cluster, and that is where the boundary is enforced: the governance plane's account
may write EHOS objects in `ehos-system` and nothing else, not their status, and not pods, secrets,
network policies or namespaces anywhere, and besides EHOS objects it may only list the nodes, the
quotas and the metrics API, to show what the installation uses ([D-90](../adr/0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md)); an application's logs it reads from the telemetry store, never from the cluster ([D-93](../adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md)); the values of the secrets people supply it writes to OpenBao, and may not read them back ([D-99](../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)); the operator's holds the narrow permissions in the
namespaces it manages. Inside the code, the `boundary` library refuses a call from one role's modules
into the other's at compile time; both depend only on the object definitions.

In EHOS 0.3.0 these have the following names in the cluster, for a release named `ehos`. The
operator realises environments and deployments.

| In this document | In the cluster |
| --- | --- |
| The environment, application and deployment objects | `EhosEnvironment`, `EhosApplication`, `EhosDeployment`, version `v1alpha1` in API group `ehos.empowered.house`, all in namespace `ehos-system` ([D-28](../adr/0028-cluster-api.md)) |
| The governance plane | Deployment and service account `ehos-governance`. Its Role allows EHOS objects in `ehos-system` and nothing else, not their status. Its ClusterRole `ehos-governance-usage` allows only `list` on nodes, resource quotas and the metrics API's nodes and pods ([D-90](../adr/0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md)). Its server's container carries the account's token, since it writes those objects; the migrations' does not ([D-26](../adr/0026-one-image-two-roles.md), [D-55](../adr/0055-operator-realises-environments-and-deployments.md)) |
| The operator | Deployment, service account and Role `ehos-operator`. It reads EHOS objects, patches them for its finalizer, writes their status, holds a leader-election lease and records events. It opens no port. The ClusterRole `ehos-operator` lets it make namespaces and read what is not secret; `ehos-operator-namespace`, which it binds in each namespace it made and nowhere else, holds its writes there and Secrets. The admission policies `ehos-operator-writes` and `ehos-environment-images` confine what it writes and what any pod in an environment runs ([D-55](../adr/0055-operator-realises-environments-and-deployments.md)) |
| EHOS's own database | The CloudNativePG cluster `ehos-governance-db`, reached over TLS verified against its CA ([D-30](../adr/0030-distribution-chart-waits-and-encrypts.md)). Migrations connect as its owner; the server as `ehos_app`, whose password is in `ehos-governance-db-runtime` ([D-39](../adr/0039-audit-record-of-platform-decisions.md)) |
| The keys that sign credentials | The Secret `ehos-governance-signing-keys`, mounted into the governance plane's server only ([D-33](../adr/0033-credential-format-and-keys.md)) |
| The secret backend | Deployment and Service `ehos-openbao`: OpenBao, one Raft node on a volume kept on uninstall, unsealed with the key in `ehos-openbao-seal`. Its roles `ehos-governance` (write), `ehos-operator` (read) and `ehos-admin` (snapshots, for the account `ehos-openbao-admin`, which no pod runs as) each accept one service account's token for the audience `ehos-openbao`. Only the governance plane's server and the operator reach it ([D-99](../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)) |

**The part facing the world never changes infrastructure.** The governance plane serves the
console, the API and agents, which makes it the most exposed component in the system, so it may
write EHOS objects and nothing else. To show what the installation uses it may list the nodes, the
quotas and the metrics API, which are numbers about the platform; never a secret, a pod's spec or a
log ([D-90](../adr/0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md)). An application's logs it reads from the telemetry store, one application ×
environment at a time, for a person bound `ehos.telemetry.read` there, never through running the
platform ([D-102](../adr/0102-an-application-s-logs-are-read-through-a-role-of-their-own-bound-per-application-and-the-platform-operator-reads-only-ehos-s-own.md)), and each read is recorded; a
compromised console could read them for the store's retention ([D-93](../adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md)). The operator opens no port. Admission is the last line and holds even
against a faulty operator: only images from the allowed registry, nothing privileged, nothing
mounted from the host. A compromised console can write a wrong desired state, read the application
logs the store keeps (D-93), and overwrite or delete a secret's value (D-99). No interface returns a
value, but it reaches one by deploying a workload that is given it, as it reaches a workload's
database, and it holds the keys that sign every credential
([D-104](../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md)).
EHOS's own record is written by the governance plane, so it shows nothing of what a compromised
one did; the cluster's audit log and OpenBao's, which it cannot write, do
([D-55](../adr/0055-operator-realises-environments-and-deployments.md), D-104). It cannot reach the
machine.

**Kubernetes stays a detail of the runtime provider.** A developer writes `ehos.yaml` and never a
Kubernetes manifest. `kubectl` is break-glass access, and a manual change inside a namespace EHOS
manages is overwritten on the operator's next pass. On-premises and cloud differ only in bindings: a
database run in the cluster or a managed one, a bundled entry point or the cloud's load balancer,
local token keys or the cloud's workload identity. That is the second axis in
[What must stay replaceable](#what-must-stay-replaceable), configuring an implementation rather than
swapping it.

### How EHOS is delivered

Three layers, three lifecycles:

```mermaid
flowchart TB
    L0["0 · The cluster<br/>installed once per server"]
    L1["1 · The EHOS distribution<br/>installed once, upgraded by EHOS version"]
    L2["2 · The client's applications<br/>arrive through EHOS, every day"]
    L0 --> L1 --> L2
```

The distribution is one versioned package, today the Helm chart in `deploy/charts/ehos`
([D-30](../adr/0030-distribution-chart-waits-and-encrypts.md)). It holds what the platform needs
before the first application exists, and grows into the full list as stages add components:

| Component | In the chart today | Later |
| --- | --- | --- |
| Definitions of the three EHOS objects | Yes, as templates kept on uninstall, so deleting the release never deletes every object of its kind | |
| Governance plane | Yes: a Deployment, with its Service, an Ingress for the console (Traefik on k3s) and a generated session key | |
| Governance database | Yes: a CloudNativePG `Cluster`, PostgreSQL by digest, or secrets naming an external database. Migrations run in an init container of the governance pod as the database's owner, serialised by a database lock; the server runs as a role that owns nothing and may only insert into and read the audit record ([D-39](../adr/0039-audit-record-of-platform-decisions.md)) | |
| Operator | Yes: a Deployment with a leader lease; only the leader acts | |
| Telemetry collector and the store that keeps logs ([D-93](../adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md), [D-94](../adr/0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md)) | Yes: the OpenTelemetry Collector as a DaemonSet and VictoriaLogs with its volume, both pinned by digest; logs read through EHOS's API and console, only by `Ehos.Telemetry` (#464) | |
| Admission rules, the stream, data services for applications, certificates, the production environment | No | Stages 5 and after |

CloudNativePG itself is a prerequisite release, not part of the chart, because Helm resolves every
kind in a release against the API server before creating anything, and because a client may already
run it. Installing EHOS is therefore two steps, which `mix ehos.cluster up` performs locally. A
version of EHOS pins the digest of every component in it, so "EHOS 1.4" always means the same set of
software, and an installation without a route to the internet receives the same package with its
images alongside.

What varies between installations is configuration of the installation, not of any application: the
console's host, the image registry, the database, where telemetry is sent, the identity provider,
and which optional components are on.

**The client's applications never become part of that package.** They reach the cluster through
EHOS, verified, approved, written as an `EhosDeployment` and realised by the operator, and their
teams never see the distribution or its configuration. Upgrading EHOS replaces its own components
while every application keeps running, because their objects are in the cluster and the new
operator takes them over. Deploying an application never involves whoever looks after the platform.

**Platform components are workloads like any other.** The telemetry collector, when it arrives, is
one of them and not a sidecar of the governance plane: a sidecar serves the one pod it lives in, and
the collector serves every workload in the installation, including while the governance plane is
down (§6.4). The operator gives each workload the collector's address and the attributes that tie
its telemetry to an application, a deployment and an environment, and the collector overwrites
whatever a workload claims under those keys. It keeps logs, and traces if the chosen store holds
them, in a store in the installation, VictoriaLogs, which narrows every query to one application ×
environment ([D-94](../adr/0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md)), or sends them to a
destination the installation binds, or both; what has neither is dropped. The governance plane reads
logs from the store for whoever is bound to read them
([D-93](../adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md)). Because export is asynchronous, a collector outage loses telemetry and
nothing else ([FM-10](../TESTING.md#between-applications)).

Installing the distribution is a package installation at first. Later only a minimal bootstrap need
be installed that way, the object definitions and the operator, with the operator managing the rest
of the platform the way it manages client applications ([D-14](../ADR.md#d-14)). The costs of running on
Kubernetes at all, chiefly that whoever maintains an installation must be able to look after a
cluster, are recorded with the decision ([D-23](../ADR.md#d-23)).

---

# Part 6 · Evidence

**What this area is for.** To answer the question the whole platform exists for, and to put the
answer in front of the person who can do something about it.

**Open in this part:** where conformance is computed across an installation and where its results
live ([G-18](../ADR.md#g-18)); a result must carry the engine version and the contract version
([G-12](../ADR.md#g-12)); where an approval is stored ([G-17](../ADR.md#g-17)).

## 6.1 What gets recorded

Every fact a process produces goes into the application's own log, written in the transaction that
changed the state, in the same words the contract uses. It stays as long as the business needs it to,
because "was the invoice that was due in March ever issued?" has to keep having an answer long after
March ([D-03](../ADR.md#d-03)).

Every governed action leaves a separate record: who asked, what they asked for, under which contract
version, and whether it was allowed. Refusals included. For actions on the platform itself this
record is in the governance database; for commands on an application it is in the application's own
schema.

One correlation identifier follows a single piece of business work across every application that
touched it. It exists from the first commit and cannot be added later, because the facts already
written will not have it (P-8). A fact carries the correlation of the work it belongs to and the
causation of the command that produced it.

## 6.2 Declared against observed

Verification happens at four moments, each asking a different question ([D-06](../ADR.md#d-06)). The
first three are gates (§1.1, §5.5). The fourth is this part, and it is not.

| Moment | Question | Reads | Fails what |
| --- | --- | --- | --- |
| Approval | Is this what we agreed? | The contract, as a graph or a brief | The workshop |
| Compile | Does the code contradict the agreement? | Contract and code | The build |
| Composition | Can these surfaces coexist? | Generated specifications across contracts | The deployment |
| Runtime | Did the agreed things happen? | The event log | Nothing; it reports |

```mermaid
flowchart LR
    C["Contract version:<br/>what should happen"] --> CMP{"Compare"}
    L[("Event log:<br/>what did happen")] --> CMP

    CMP --> R1["Happened as agreed"]
    CMP --> R2["Agreed, never attempted"]
    CMP --> R3["Attempted, and failing"]
    CMP --> R4["Happening, never agreed"]
    CMP --> R5["Nothing has run at all"]
    CMP --> R6["Work is still waiting"]
```

**How the comparison is made.** The conformance engine is `ehos-contract`, the library inside the
application ([Where the pieces physically are](#where-the-pieces-physically-are)). It reads the
contract version in force and the application's own log, nothing else, and produces a report as
data. The report carries the engine version and the contract version it was computed against, so two
reports can be compared and a finding can be traced to the rule that produced it. What is not yet
designed is the rest of the path: when the engine runs, where a report is stored, and how reports
from several applications, possibly computed by different engine versions, become one company-level
picture ([G-18](../ADR.md#g-18)). Moving the engine into EHOS would require log data to cross the
boundary, which P-3 forbids, so the answer is not that.

Six outcomes, and collapsing any of them into "fine" or "broken" is how the report stops being read
([D-13](../ADR.md#d-13), P-9). "Nothing has run yet" is not "it ran and was fine". "Work is still
waiting" is not "the step was skipped". The three that look alike from a distance, never attempted,
attempted and failing, and still queued, need three different people to do three different things.
The full list of what is told apart is the drift catalogue in
[TESTING.md](../TESTING.md#b2-the-drift-catalogue).

The comparison reads the application's own log and nothing else. The stream keeps facts long enough
for consumers to catch up, which is a different job and a much shorter horizon. Evidence that expires
on somebody else's retention policy is not evidence.

## 6.3 Who gets told

Who receives a finding follows from how the rule was written, not from a field someone filled in
([D-18](../ADR.md#d-18)):

| The rule is | Enforced by | A breach means | Goes to |
| --- | --- | --- | --- |
| A decision function in the code | The application | A developer's defect | The developer |
| An assertion with a deadline | The platform | The platform failed to watch, or the work never happened | The platform operator, then the process owner |
| A command only a human principal may issue | A person | The process failed; the code was correct | The process owner |

A process names an accountable role rather than a person, because a report addressed to someone who
left is a report nobody reads.

This is the one check in the system that never blocks anything. A conformance breach is a finding
for a named role, never a failed build ([D-06](../ADR.md#d-06)).

## 6.4 When something breaks

**EHOS configures the path. It is not on it** (P-7, [D-14](../ADR.md#d-14)). It decides what is
exposed, at what address, with which credentials and which grants, and then a call from a person, or
from one application to another, goes straight to the application that serves it. There is no proxy
in the middle.

Two properties of every workload make that possible. A caller's credential is **verified locally**,
against the keys EHOS publishes, which the application fetches and caches (§4.1,
[FM-19](../TESTING.md#authority)). And the capabilities a caller holds **travel in its credential**,
not looked up per call ([D-33](../adr/0033-credential-format-and-keys.md)). The cost is paid openly: a
removed binding takes effect when the credential expires, not instantly. For a person that is at
most ten minutes. For a workload's own grants the bound is unset, because its credential is not
designed yet, except for its reading of EHOS's people directory, which EHOS decides at each call
([D-81](../adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)) ([G-20](../ADR.md#g-20), [FM-20](../TESTING.md#authority)).

EHOS is not on the path of a call, but it is on the path of a browser session every ten minutes
([D-64](../adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md)). While the governance
plane is down, a request that carries a credential is still decided, and a session whose credential
expires cannot be renewed: its person is signed out of the application's pages until EHOS returns,
and nobody new signs in. A longer credential would soften that at the cost of the bound above, and
was not chosen.

One read puts EHOS on the path deliberately: an application that lists the company's people asks
EHOS's directory each time, and keeps no copy of it
([D-81](../adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)).
While the governance plane is down, a page that needs the list says so; the application's other
pages and every command are unaffected.

```mermaid
flowchart TB
    A["The governance plane is down:<br/>registry · grants · deployment"] --> A1["Every application keeps serving.<br/>Nothing new can be deployed, granted<br/>or created."]
    B["The stream is down"] --> B1["Producers commit normally.<br/>Facts wait, consumers catch up."]
    C["A declared external<br/>system is down"] --> C1["The run is suspended, not in breach.<br/>The rule was not broken."]
    D["One consumer is down"] --> D1["Everyone else continues.<br/>Its work waits for it."]
```

Each row is a test in [TESTING.md](../TESTING.md#outages) ([FM-11](../TESTING.md#outages) to
[FM-15](../TESTING.md#outages)). Every row has the same shape: what was already agreed and already
recorded keeps standing, and only what needs a decision stops. That is what separates a platform
outage from a business outage.

The first row says *the governance plane* rather than *EHOS* on purpose. EHOS also operates things
that are on the path, the stream, the data services and the secret backend, and those have their own
failure behaviour, which is the rest of this picture. "EHOS is down" is not one event.

The third row is why every external dependency is declared and named after the business fact it
provides rather than the vendor: "we broke the rule" and "the system we depend on was down" look
identical in a log and are different findings.

The cluster keeps the first row without extra work: it keeps running what it was last told to run
when the governance plane, the operator or even its own control plane is down (§5.8). What happens
when the governance plane returns is not designed ([FM-12](../TESTING.md#outages)).

---

# Across the six areas

Four things do not belong to any one part because every part touches them: where state lives, what
has a lifecycle, what must stay replaceable, and the rules and properties the whole system is held
to.

## Where the state lives

Who holds what. The governance plane holds decisions and the record of them, the execution plane
holds business data, and neither reads the other's store directly.

| State | Owner | Lives in | Retention | Notes |
| --- | --- | --- | --- | --- |
| Contract versions and their declared surfaces | Process owner; registered by the platform | Application repository; the registry holds the version in force | Every version that was ever in force | The approved artifact ([D-17](../ADR.md#d-17)) |
| Approvals of a contract version | **Open** ([G-17](../ADR.md#g-17)) | — | Must outlive the version | The authority claim depends on this |
| Specification digests, artifact digests | Governance | Governance database, per deployment | Life of the deployment record | Binds a running artifact to a verified surface |
| Dependency graph | Governance | Derived from declarations and active deployments | Recomputed | Enterprise reasons across it ([D-20](../ADR.md#d-20)) |
| Desired state, deployments, verification results | Governance | Governance database, mirrored to the cluster as EHOS objects | Full history, for audit | Status machine in [Lifecycles](#the-four-things-with-a-lifecycle) |
| People, role bindings | Governance | Governance database | Bindings outlive deployments | Scoped to the platform, one application, or an application × environment ([D-24](../adr/0024-identity-issued-by-ehos.md), [D-31](../adr/0031-roles-and-the-union-credential.md)) |
| Signing keys | Governance | A Kubernetes Secret mounted into the governance plane, never the database | Rotated by hand, the previous key kept for one credential lifetime | [D-33](../adr/0033-credential-format-and-keys.md) |
| Application manifests and the version in force per environment | Governance | Governance database | Every version, for audit | [D-32](../adr/0032-application-manifest.md) |
| Audit records of platform actions | Governance | Governance database | Longest retention in the system | Permitted *and* denied ([§4.4](#44-where-a-permission-actually-stops-something)) |
| Actual state of the cluster | The operator reports it; the cluster holds it | EHOS objects' `status`; the cluster's own objects | Current | Never written by the governance plane ([D-28](../adr/0028-cluster-api.md)) |
| Business tables | The owning process | Its own schema, one database user per workload | The business decides | No cross-schema access (P-3) |
| Domain event log | The owning process | Same schema, same transaction | The application decides, because "was the March invoice ever issued?" must stay answerable | Conformance reads this and nothing else |
| Relay checkpoint | The owning process | Same schema | Current; the log itself is the outbox | [D-03](../ADR.md#d-03), [D-41](../adr/0041-integration-events-publish-consumes-and-inbox.md) |
| Inbox / processed events | The consuming process | Its own schema | Long enough to make a redelivery a no-op | [D-04](../ADR.md#d-04) |
| Command receipts and audit of commands | The owning process | Its own schema | Long enough for the caller's retry window; audit as long as the log | Idempotency of commands; [FM-21](../TESTING.md#authority) |
| The last key set EHOS published | The application, through `eh_os_contract_auth` | Its own schema | Until replaced by the next successful fetch | [D-34](../adr/0034-verifier-in-ehos-contract.md) |
| Conformance results and reports | **Open** ([G-18](../ADR.md#g-18)) | — | Evidence for an auditor, so long | Must carry engine version *and* contract version ([G-12](../ADR.md#g-12)) |
| Secret values | The backend, never EHOS | OpenBao in the installation, its data on a volume kept on uninstall and sealed with a key the chart keeps ([D-99](../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)) | Every version a deployment may pin | EHOS stores metadata, scope and a reference |
| Telemetry | Platform operator | VictoriaLogs in the installation, the applications in one tenant with every query narrowed to one application × environment and EHOS in a tenant of its own ([D-94](../adr/0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md)), or a destination the installation binds | Operational: in the store, seven days unless the installation sets otherwise; a bound destination keeps what it receives by its own retention | Attributed by the collector from the pod; an application's logs read through EHOS with `ehos.telemetry.read` and EHOS's own with `ehos.platform_telemetry.read` ([D-102](../adr/0102-an-application-s-logs-are-read-through-a-role-of-their-own-bound-per-application-and-the-platform-operator-reads-only-ehos-s-own.md)), every read recorded ([D-93](../adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md)) |

The governance database is PostgreSQL, run in the cluster by CloudNativePG or supplied externally,
and reached only over TLS with its certificate verified unless the installer turns that off for an
external one ([D-30](../adr/0030-distribution-chart-waits-and-encrypts.md)). It is EHOS's own store
and is distinct from the data services bound to applications (§5.4): never one of them, and
reachable in the cluster only from the governance plane, its own instances and CloudNativePG's
operator ([D-60](../adr/0060-ehos-database-apart-and-confined.md)).

**Redaction is a mechanism, not a hope.** A field marked for dropping is transformed once, before
anything else, so the log, the handlers and any queued job arguments all hold the same redacted
version. A retention policy the queue can bypass looks satisfied and is not.

## The four things with a lifecycle

Four state machines. They are the backbone of the governance plane, and a block is designed against
them rather than the other way round.

### Contract version

```mermaid
stateDiagram-v2
    [*] --> drafted
    drafted --> verified: project checks and platform checks pass
    verified --> trialled: running in an ephemeral environment, with a link
    trialled --> approved: the accountable role approves it at promotion
    approved --> in_force: activated in production
    in_force --> superseded: a later version is activated
    in_force --> withdrawn: the process is retired
    superseded --> [*]
    withdrawn --> [*]
```

Approval comes after the trial, not before it, so the person approving has been able to watch the
thing run (§5.5). It attaches to a version, and correcting something means correcting the contract
and regenerating every rendering of it ([D-17](../ADR.md#d-17)). A contract version is what separates
legitimate historical behaviour from drift, so superseded versions are never deleted.

The commit records who changed the contract and what the diff was. The approval records that a named
role agreed to the change, and it is a different fact with a different author: a merge is a
developer's judgement about code, and this product's claim rests on a business role's judgement about
meaning. §5.5 says when the approval is created. Where it is stored is **open**
([G-17](../ADR.md#g-17)).

### Deployment

`pending → verifying → verified → activating → active → superseded`, with `failed` reachable from
any pre-active state, `rolled_back` from `active`, and `withdrawn` for a deployment taken down with its
ephemeral environment
([D-100](../adr/0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md)).
A deployment that is `active` in an ephemeral environment is a **candidate**, which is what being
trialled means. A deployment to production is decided only when a promotion of a candidate is
approved, and the promotion, a record of its own, holds `requested → approved | refused | withdrawn`
([D-105](../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)). Built so far: `pending → activating → active → superseded`, with `failed` and
`withdrawn`; `verifying` and `verified` come with D-16's build stage.

Each state is a distinct answer to "what is running, and what was checked", and a failed verification
has to be tellable from a failed activation. `verified` is what puts a candidate on the list of
things that could be promoted, and the promotion's approval is where the accountable role's signature
attaches. The same artifact digest carries through the candidate, its promotion and the production
deployment, which is what makes promotion a decision about a digest rather than a second build. When the governance plane activates a deployment it writes it to the cluster as
an `EhosDeployment`, and `active` is confirmed by the operator's status, not assumed.

### Environment

`requested → provisioned → active → expired → destroyed`. Production never expires; an ephemeral
environment carries a time limit and is removed when it runs out. In the cluster the environment is
an `EhosEnvironment`, and `provisioned` means the operator has reported its namespace, quota and
network rules in place.

Who may create which type is policy rather than code. Production is created once, during onboarding.
A permanent non-production environment is created by an application administrator. An ephemeral one
is created by any developer or by CI, with no review at all, and that is why the resource argument in
[D-08](../ADR.md#d-08), rather than the access argument, decides where production data lives.

### Grant

A grant is created by approval, scoped to application × environment × capability, and is not a global
property of an application ([D-10](../ADR.md#d-10)). Revocation must take effect on retrieval, not only
at the next deployment ([PE-09](../REQUIREMENTS.md#pe-09)). A revocation reaches a running workload
when its token expires or when the workload is told; the second path, and the bound on the first,
are not designed ([G-20](../ADR.md#g-20)).

## What must stay replaceable

What must be replaceable without touching the contract or the evidence plane. Each ships exactly one
reference implementation in v1 and a behaviour contract; a seam with no second implementation is a
guess, so each names how it will be proven.

| Seam | v1 reference | Proven by |
| --- | --- | --- |
| Identity provider | EHOS issues tokens itself; people sign in to EHOS ([D-24](../adr/0024-identity-issued-by-ehos.md)) | A client's identity provider upstream of EHOS's sign-in, with tokens unchanged, before the pilot goes live |
| Runtime provider | k3s, with EHOS as an operator (§5.8); k3d locally | The same operator on a managed cloud cluster, differing only in bindings |
| Data service provider | Shared PostgreSQL, schema per application × environment; the governance database on CloudNativePG | An external, platform-unmanaged database bound to an application, and an external governance database |
| Secret backend | OpenBao in the installation, environment-scoped paths, written by the governance plane and read by the operator ([D-99](../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)) | A second backend behind the same references, such as a cloud's secret manager |
| Event transport | `EhOsContract.Bus`: a relay over the log, in-process inside one deployment unit; between containers open ([D-41](../adr/0041-integration-events-publish-consumes-and-inbox.md), [G-16](../ADR.md#g-16)) | A durable broker behind the same behaviour, passing the library's shared adapter suite |
| Model gateway | One provider | A second provider under the same usage and access policy |
| Integration gateway | Direct adapter | Contract named after the business fact, never the vendor |

Two seam rules apply outside the table. An adapter is named after the business fact rather than
the vendor, so that a conformance check can distinguish "we broke the rule" from "the system we
depend on was down" (§6.4). And swapping an implementation is separate from configuring one: these
are two axes, and collapsing them is what makes a platform impossible to move between a laptop,
on-premises and cloud ([REQ-09](../REQUIREMENTS.md#req-09)).

## Rules, and where each is enforced

The nine properties in the next section are what every component must keep. These are the narrower
rules the document states along the way, each with the mechanism that turns it into a refusal and the
test that proves it. A rule with no row here is a convention, and the document should not call it a
rule.

| Rule | Enforced by | Test |
| --- | --- | --- |
| Nothing is verified in production | Verification runs in a throwaway environment created for the candidate ([D-16](../ADR.md#d-16)), and production's deployment is decided only from an approved promotion of a candidate ([D-105](../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)). Until D-16's build stage exists, the candidate is tried, not verified | [TESTING.md](../TESTING.md) A.2 |
| An image is pulled by digest, never by tag | The `EhosDeployment` schema, validated by the API server ([D-28](../adr/0028-cluster-api.md)) | `test/cluster`, [evidence/stage-3.md](../evidence/stage-3.md) |
| Promotion moves a digest, not a version | The governance plane compares digests at promotion | [FM-26](../TESTING.md#environments-and-promotion) |
| A test environment cannot reach production's facts | Per-environment stream namespace and credentials, refused by the transport | [FM-22](../TESTING.md#environments-and-promotion) |
| A test environment never holds a live credential | Secret scope includes the environment | [FM-23](../TESTING.md#environments-and-promotion) |
| No principal reads a secret value back | The API has no operation that returns a value | [FM-24](../TESTING.md#environments-and-promotion) |
| A conformance breach never fails a build | The runtime moment produces a report, and no gate consumes it ([D-06](../ADR.md#d-06)) | By construction; TESTING.md B |
| A principal is authenticated, never asserted | The token's subject is set by EHOS at sign-in; nothing in a call names who is calling ([D-31](../adr/0031-roles-and-the-union-credential.md)) | [FM-16](../TESTING.md#authority) |
| A deployment credential is not a runtime credential | Separate principal kinds; audience-bound tokens | [FM-17](../TESTING.md#authority) |
| An agent never holds more than its owner | The grant is refused at creation | [FM-18](../TESTING.md#authority) |
| The governance plane changes no infrastructure | Its service account may write EHOS objects in `ehos-system` and nothing else; beyond them it may only list nodes, quotas and the metrics API, and write the values of secrets to OpenBao without reading them ([D-26](../adr/0026-one-image-two-roles.md), [D-90](../adr/0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md), [D-99](../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)) | `test/cluster/governance_access_test.exs`, `test/cluster/secrets_backend_test.exs`, [evidence/stage-3.md](../evidence/stage-3.md) |
| The operator opens no port | Its release starts no endpoint; verified from the image and in the cluster | `test/cluster/operator_test.exs`, [evidence/stage-3.md](../evidence/stage-3.md) |
| Health endpoints are never public | Served on a port the Service and Ingress do not carry | [evidence/stage-3.md](../evidence/stage-3.md) |
| A manual change in a managed namespace does not persist | The operator's reconciliation loop, and its watches of what it made ([D-65](../adr/0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md)) | A change to a deployment's objects, undone within 25 s: `test/cluster/rollout_test.exs`, `test/cluster/governance_stopped_test.exs`, [evidence/stage-5.md](../evidence/stage-5.md). An environment's own objects (its network rules, quota, limits) come back at the operator's periodic pass, every 30 s, which no test shows yet (#130); an object someone adds by hand, with the rights to, stays |

## What holds across all six areas

Nine properties. Everything else is implementation, and any component that breaks one of these is
wrong however well it works. Each has a test whose job is to break it
([TESTING.md A.1](../TESTING.md#a1-the-nine-properties)).

1. A state change and the fact it produces are written together, or neither is.
2. Nothing is declared twice. Capabilities, interfaces, diagrams and permissions are all derived from
   the contract, so there is no second copy to drift.
3. No application reads another's data directly. It asks, through a governed entry point.
4. Every surface, console, CLI, agent, frontend, a client's own script, reaches the same
   authorization decision. There is no back door.
5. The platform never inspects application code. Only declarations, interfaces and the log.
6. Asking for a permission is not having it, and every grant is specific to one environment.
7. EHOS configures the path between applications and is not on it, so running applications keep
   working when the governance plane is down. Only changes to what should run stop.
8. A correlation identifier is attached from the first commit, so one business process can be
   followed across applications.
9. An unanswered question is never reported as a negative answer.

## Where the rest is

| You want | Read |
| --- | --- |
| Why a choice was made, and what it beat | [ADR.md](../ADR.md#decisions) for `D-01`–`D-23`, [adr/](../adr/README.md) from `D-24` |
| What is still undecided, and what it blocks | [ADR.md](../ADR.md#known-gaps) |
| What could turn out to be untrue | [ADR.md](../ADR.md#bets) |
| The product, its users and their jobs | [VISION.md](../VISION.md) |
| What must be true to deliver it | [REQUIREMENTS.md](../REQUIREMENTS.md) |
| How each requirement and property gets proven | [TESTING.md](../TESTING.md) |
| What gets built, in what order | [ROADMAP.md](../ROADMAP.md), and the open stage's plan under `docs/plans/` while a stage is running |
| How to run EHOS on this machine | [DEVELOPMENT.md](../DEVELOPMENT.md) |
| What each version added | [CHANGELOG.md](../../CHANGELOG.md) |
| What has been proven so far | [evidence/](../evidence/) |
| A worked two-application example | [examples/bounded-contexts.md](../examples/bounded-contexts.md) |
