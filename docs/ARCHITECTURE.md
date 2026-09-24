# EHOS architecture

**Status: proposed, not built.** This is the shape of the platform, organised as six areas. Each area
opens with what it is for and then goes into how it works. Read in order, it is the whole system;
read one part, it is that part.

Why each choice was made, what it beat, and what is still unresolved are in [ADR.md](ADR.md):
decisions `D-01`–`D-23`, gaps `G-01`–`G-20`, the bets that could prove untrue and the requirement
coverage. Per-component specifications become `VISION_<component>.md` documents, per
[BUILDING.md](BUILDING.md).

Where something is easier to show than to state, it is shown with Sales and Delivery, the repository's
reference contexts from [examples/bounded-contexts.md](examples/bounded-contexts.md). Every rule here
is written to survive deleting the example.

---

## The question, and the six areas

A company's software drifts away from what the business agreed it should do, and nothing fails when
it happens. An invoice that should have been issued is not issued. No exception is raised, no
dashboard turns red, and the code that should have run simply never ran. Tests tell you a module
works. Monitoring tells you the server is up. Neither answers this:

> Does the deployed software still do what the company agreed it should do?

Answering it needs three things: the agreement has to be an artifact with an owner and a version,
what actually happened has to be recorded in the same words the agreement uses, and the two have to
be compared, with the difference reaching someone who can act on it.

```mermaid
flowchart LR
    A["1 · The agreement<br/>what the business decided"] --> B["2 · The application<br/>one process, running"]
    B --> C["3 · The system<br/>applications cooperating"]
    C --> D["4 · Authority<br/>who may do what"]
    D --> E["5 · Operation<br/>getting it running,<br/>and keeping it running"]
    E --> F["6 · Evidence<br/>whether it still matches"]
    F -. corrections .-> A
```

The line runs from what was agreed to whether it is still true, and then back. Everything in this
document sits in one of those six places.

### The words it uses

Twelve words carry the whole document. The full normative glossary, with what each term explicitly
does *not* mean, is in [ADR.md](ARCHITECTURE.md#the-words-it-uses).

| Word | What it means here |
| --- | --- |
| **Contract** | The business agreement, expressed as code in the application's repository, generated from the workshop material, corrected and approved by the process owner, versioned. Not an OpenAPI file — those are generated from it. |
| **`ehos.yaml`** | The file in a workload's repository saying what it needs from the platform in order to run: data, secrets, capabilities, what it publishes, what it serves. Declares intent, never a grant and never a hostname. Not called a manifest, because OCI already uses that word for something else in this same pipeline. |
| **Command** | An intention to change something. Declared in the contract, because a command is where a rule is decided and where a fact is born. |
| **Query** | A request for current state. Not in the contract: it changes nothing and creates no fact. |
| **Fact** (event) | Something that already happened, recorded in the application's own log in the same transaction that changed the state. |
| **Capability** | A grantable permission over one command or one subscription. Derived from the declared command, never written by hand. |
| **Grant** | A capability given to somebody, for one application, in one environment. Never a global property. |
| **Principal** | Anything that can act and be held to it: a person, an agent, an application at runtime, a deployment, or a person acting through an application. |
| **Process** | One business process, with one contract and one accountable role. Several can live inside one workload. |
| **Workload** | Anything EHOS deploys: a business application, a utility service, or a frontend. Only the first has a contract. |
| **Environment** | A separate instance of the platform with its own data, credentials and policies. |
| **Conformance** | The comparison of what the contract declared against what the log observed. **Drift** is the difference: behaviour that was never declared, or declared behaviour that stopped. |

### Where the pieces physically are

EHOS runs *beside* the client's applications, not underneath them. They are independent workloads
with their own repositories, releases and data, and EHOS never reads their databases. "Beside" is
about data and traffic, not about who starts them: EHOS decides what runs, and the cluster it runs
on starts it (§5.8).

```mermaid
flowchart TB
    subgraph proj["The client's project — their code, their data"]
        OTP["One process per business process<br/>contract · own tables · own event log"]
        PNS["A library inside it:<br/>reads the contract, writes the log, compares them"]
        OTP --- PNS
    end

    subgraph ehos["EHOS — a separate system with its own lifecycle"]
        GOV["Decides:<br/>what exists · who may act · what should run"]
        EXEC["Carries:<br/>facts between applications · data · secrets"]
        EXP["Shows:<br/>console · CLI · API · agents"]
    end

    proj -->|"artifact + contracts + evidence"| ehos
    ehos -->|"identity · data · secrets · configuration"| proj
```

---

# Part 1 · The agreement

**What this area is for.** To turn how a company actually works into an artifact that a machine can
check and a person can approve. Everything downstream — the code, the permissions, the evidence —
comes out of this one thing.

## 1.1 Where the contract comes from

Almost nothing here is written by hand. A workshop is held with the people who do the work, and what
it produces — transcripts, examples, the rules somebody says out loud — is kept in the repository as
material. The contract is generated from that material. The application is generated from the
contract and the same material.

```mermaid
flowchart LR
    W["Workshop with the<br/>people who do the work"] --> M["The material it produced:<br/>transcripts · examples · rules"]
    M --> C["The contract,<br/>generated"]
    C --> OK{"The process owner<br/>corrects and approves"}
    M --> CODE["The application:<br/>structure · decisions ·<br/>interfaces · screens · client"]
    C --> CODE
```

The human job is correcting and approving, not authoring. That review is the only mandatory gate in
the pipeline, and the one place where somebody who understands the business can catch a contract that
is coherent, compiles, and is wrong. A workshop that produces thirty examples and zero corrections
has told you nobody read them.

## 1.2 What the contract declares

It covers what changes things and what happened, and nothing else.

**Commands** — every way this process can be asked to change something. A command is where a rule is
decided and where a fact is born, which is why it is the unit the agreement is written in.

**Facts** — what this process produces when it does change something, in past tense, in the
business's own words.

**Rules, exceptions and expected outcomes** — including the ones that would otherwise live only in
conversations: what must be true before a step is allowed, what happens when it is not, and who
decides.

**Dependencies** — what this process needs from other processes and from systems outside the company,
each named after the business fact it provides rather than after the vendor.

Queries are deliberately absent. A read changes nothing, creates no fact, and carries no rule for
anyone to approve, so stretching the contract to cover reads would turn it into an interface
description language with worse tooling.

## 1.3 What comes out of it

```mermaid
flowchart LR
    C["The contract"] --> G1["Structure and<br/>migrations"]
    C --> G2["The interfaces<br/>other systems read"]
    C --> G3["The client others<br/>call you through"]
    C --> G4["Capabilities and<br/>their refusal tests"]
    C --> G5["The graph and the brief<br/>a stakeholder reads"]
```

Generation is layered rather than one big prompt. Structure comes out the same way every time. The
decisions that need judgement are generated one at a time, each carrying the example approved for it
as its own test. Nothing is edited in place afterwards, because a hand-patched file can no longer be
regenerated and quietly becomes the only copy that is true.

Everything in that picture is a rendering of one artifact. The picture a stakeholder is shown is not
a drawing somebody tidied before the meeting — it is regenerated from the contract, which is why it
cannot flatter it.

## 1.4 Why it is worth the trouble

If everything is generated, the first version could have been produced without a contract at all. The
contract earns its keep on the second iteration: it lets you come back later and ask whether what is
running still matches what was agreed, and tell a legitimate change from a drift. Generated code
cannot answer that about itself.

Generation is what gets the contract written. The contract is what gets you the evidence.

---

# Part 2 · The application

**What this area is for.** To be the place where business work actually happens, owning its own
meaning, its own rules and its own data — and to produce, as a by-product of doing that work, the
record that Part 6 reads.

## 2.1 What a workload is

Three kinds, and only one of them carries an agreement.

**A business application** implements one or more business processes. It has a contract, it produces
facts, and it owns authoritative data.

**A utility** converts a file, sends mail, reads a scanned document. It produces no business fact, so
there is nothing for a process owner to agree to and no contract to write. It can be written in any
language.

**A frontend** is a workload too, deployed like the others. One per product rather than per process:
a CRM is fifty processes, and fifty micro-frontends is the wrong unit. A frontend that serves only
the application it ships with may live inside that application's workload, as its own endpoint; it
becomes a workload of its own when it serves several applications. → [D-22](ADR.md#d-22)

The rule that keeps the categories honest: publishing a business fact requires a contract. Serving
requests does not. A utility that starts emitting facts has stopped being a utility.

## 2.2 What it owns, and what it must not touch

An application owns its tables, its event log and its outgoing queue, inside its own compartment of
the database with its own credentials. No application reads another's data directly — it asks,
through a governed entry point, where authorization runs.

That rule is not about mistrust between teams. It is what keeps a later split cheap: when a process
has to move into its own deployment, moving it is a data move rather than an untangling.

## 2.3 How a command runs

```mermaid
sequenceDiagram
    participant U as Person, system or agent
    participant S as Frontend · CLI · MCP
    participant A as The application
    participant DB as Its own database

    U->>S: intent
    S->>A: command + who is asking + correlation id
    A->>A: may this principal issue this command?
    A->>DB: change the state
    A->>DB: record the fact, same transaction
    A->>DB: queue it for other applications, same transaction
    A-->>U: a receipt of this application's decision
```

The state change and the fact are written together or not at all. That single property is what makes
the log evidence rather than logging: if the state changed, the fact exists, and no crash can leave
one without the other.

The receipt is this application's decision, not a promise that anyone downstream accepted it.

A refusal is recorded as carefully as a success. "This agent asked to do this and was not allowed" is
evidence, not an absence.

## 2.4 How the pieces inside it talk

One workload usually holds several processes — Intake and Engagement both live inside Delivery, one
artifact, one runtime, one deployment. They are together because they belong to one team and change
together, not because they are one thing.

```mermaid
flowchart LR
    subgraph W["One workload: Delivery"]
        direction TB
        A["Engagement"] -->|"its governed entry point,<br/>separate transaction"| B["Intake"]
        A -. "never reads directly" .-x T[("Intake's tables")]
        B --- T
    end
```

**A sibling is reached the same way a stranger is.** Engagement does not read Intake's tables; it
issues a command or a query at Intake's own entry point, where the authorization check runs. Inside
one runtime that is a function call and costs nothing, but it is the same call the generated client
would make over the network — which is why moving Intake into its own image later is a
configuration change rather than a rewrite.

**And that call does not join the caller's transaction.** In one runtime sharing one database
connection, joining it is what happens by default, and it is the expensive mistake. Two processes
that commit together are coupled in a way no diagram shows, and splitting them later stops being a
data move and becomes a redesign — exactly when the split is needed and least affordable.

**Not everything that happens inside needs to leave.** A process records its own facts as it works;
most of them concern nobody else. Telling another process in the same runtime that something happened
is cheap and immediate, and it is a different mechanism from publishing a durable fact to the rest of
the company. Confusing the two is how an internal note ends up as an interface somebody depends on.

## 2.5 How it is reached

An application exposes its own API and, usually, its own frontend. Both live at addresses EHOS
assigned; a team does not arrange its own.

**Only what opens a port is reachable at all.** One workload holds several processes in one runtime,
and they reach each other by function call (§2.4), so most of them never listen on the network and
there is nothing to close. What listens is whatever starts a server — typically one endpoint for the
API and one for the frontend.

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

Reachability is decided in four layers, and only the first two belong to the team:

| Layer | Decided by | Decides |
| --- | --- | --- |
| The code | The developer | Which endpoints start, on which port. The port comes from the environment, not the code |
| `ehos.yaml` | The developer | What the workload serves and which of it is meant to be public (§5.1). Intent, not a decision |
| Address inside the installation | EHOS | A stable name per served port, handed to dependants as a binding |
| Exposure and callers | EHOS | Whether a port is reachable from outside and under which domain; which workloads may connect to it, derived from grants |

Asking to be public is not being public, for the same reason asking for a permission is not having
it (§4.2). Two things are never reachable from outside: the runtime's own clustering port, because
distribution never crosses a workload ([D-02](ADR.md#d-02)), and health and metrics endpoints, which
only the platform reads.

Its declared commands are also callable directly:

```bash
ehosctl login                                   # establishes who you are
ehosctl identities                              # the identities you hold
ehosctl app sales win_opportunity --identity <id> <payload>
```

This reaches the same command a screen would issue, with the same authorization behind it. That is
what lets a company hand a process to a supplier and still drive it from its own systems. A frontend
alone cannot do that.

**Who is calling is established by signing in, never by a flag.** `ehosctl login` gets a short-lived
credential, and every later call carries it. A parameter that asserted an identity would be
impersonation with extra steps: anyone who can type could claim to be anyone, and the record of who
did what — which is the thing this whole platform is built to produce — would be worth nothing.

**The flag selects, it does not assert.** A person can hold more than one identity: themselves, and a
role they operate under. `ehosctl identities` lists the ones they already hold, and `--identity`
picks which to act as for this call. Naming one you do not hold is refused, exactly as calling a
command you have no capability for is refused.

**Machines never sign in.** CI authenticates as its own deployment identity, and a running
application acts as itself. The same command issued from a laptop, from a pipeline and from a
customer's own system carries three different principals by construction rather than by
configuration — which is why the record can say which of them did it.

---

# Part 3 · The system of applications

**What this area is for.** To let several applications make one company's operating system, without
any of them becoming the owner of everybody else's meaning.

## 3.1 Three ways things talk

Everything that crosses a boundary in this system is one of three things, and each has its own
transport for a reason.

```mermaid
flowchart LR
    C["A command:<br/>do this"] --> C1["One named receiver.<br/>May be refused."]
    E["A fact:<br/>this happened"] --> E1["No named receiver.<br/>Cannot be refused —<br/>it already happened."]
    Q["A query:<br/>what is true now"] --> Q1["One named receiver.<br/>Changes nothing."]
```

Commands and queries go straight to the application that owns the thing, because they have a
recipient and expect an answer. Facts go onto the stream, because the publisher should not have to
know who cares. A fact says something changed; if you need the current state, you ask the owner.

Getting this wrong in either direction is the usual way an event-driven system goes bad. Turn
everything into a fact and nothing has an owner or an answer. Turn everything into a call and every
application knows about every other one.

## 3.2 How a fact crosses a boundary

```mermaid
sequenceDiagram
    participant P as Sales
    participant Q as Queued in Sales' database
    participant ST as The stream
    participant D as Delivery

    P->>Q: written with the state change
    Q->>ST: published afterwards
    ST->>D: delivered, possibly more than once
    D->>D: seen this one before?
    D->>D: its own rules decide whether to accept
```

Only a deliberately chosen subset of facts crosses. What an application records internally is its own
business; what it publishes is an interface someone else can depend on, and publishing all
twenty-nine internal facts of a process publishes twenty-nine interfaces nobody agreed to.

A published fact carries enough for the receiver to react without calling back, and no more. An
identifier alone leaves the receiver stuck whenever the sender is down, which is the independence
asynchrony was bought for. The sender's entire internal state is the opposite failure: now the
receiver depends on the sender's internals.

What crosses is a copy of something that already happened, never a request. Delivery cannot refuse
a fact or send it back; it can only decide what to do about it, under its own rules.

## 3.3 What carries the facts

The stream is a durable broker, and each of those words is doing work.

**Durable**, because a consumer that was down for an hour has to receive what it missed rather than
discover a hole. Subscriptions are long-lived and remember their position, so restarting a consumer
resumes it instead of resetting it.

**A broker**, because the publisher must not know who is listening. Sales publishes that an
opportunity was won; whether that matters to Delivery, to Reporting, to both or to nothing new next
quarter is not Sales' business, and adding a fourth listener is not a change to Sales.

Three properties follow, and they are what an application has to be written against.

**A fact arrives at least once.** No transport does exactly-once honestly, so it can arrive twice.
The contract declares which fields make two arrivals the same occurrence, which puts the problem in
one reviewed place instead of silently in every handler.

**Order is per thing, not global.** Facts about one invoice arrive in order; facts about different
invoices have no relationship worth relying on. A process that genuinely depends on sequence says so
as allowed transitions between states, rather than hoping a queue is well behaved.

**Isolation is per environment.** A test environment has its own space on the stream, its own
credentials and its own subscriptions. A workload in an ephemeral environment cannot subscribe to
production facts or publish into them, which is the mechanism behind the promise in §5.3 rather than
a naming convention everyone is asked to respect.

Retention is a policy, not an archive. The stream holds facts long enough for consumers to catch up
and for an operator to look at what happened. Historical and current data come from the application
that owns them.

## 3.4 Dependencies and versions

Every dependency is declared and every deployment is recorded, so the platform knows the shape of the
system without anyone drawing it: who publishes what, who reads it, and which versions are live
where.

A breaking change is not forbidden, it is made visible. Two versions of a fact can be published side
by side while the applications that read it migrate, and the old one is withdrawn when nobody reads
it any more.

## 3.5 What collides, and when it is caught

Five kinds of collision, in increasing order of how hard they are to see.

**Two applications claim the same name** for a fact or a route. Caught from the declarations alone.

**An application declares something in another's namespace.** Caught from the declarations plus who
is asking.

**A sender stops emitting a field a declared reader uses.** Needs the dependency graph.

**A reader is still on the old version** while only the new one is produced. Needs the graph plus what
is actually deployed.

**Two contexts both claim to own the same business fact**, meaning different things by it. This one
cannot be decided mechanically — two teams can legitimately both care about invoices — so the
platform surfaces the pair and a person decides.

The first four block a deployment. Catching them is the reason contracts are registered centrally at
all.

---

# Part 4 · Authority

**What this area is for.** So that people, systems and agents can all act on the same operations,
every action is one the company chose to allow, and all of it can be accounted for afterwards.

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

They are deliberately separate identities. A deployment credential must never become a runtime
credential: an application that gets compromised should not thereby be able to deploy a new version
of itself.

## 4.2 Capabilities and grants

A capability is never written by hand. It comes from a declared command, which means the list of
everything an application could possibly do is finite, enumerable, and can be printed for a process
owner to approve. A system without declared commands cannot produce that list at all.

An application declares what it needs; the platform decides whether to grant it, and does so per
environment — permission on staging is not permission on production. A release that asks for more
than the last one waits until somebody approves the difference, which turns an expansion of trust
into a decision rather than a diff nobody read.

## 4.3 Agents

An agent is a principal like any other: its own credential, its own grants, and those may never
exceed its owner's. Without that rule, creating an agent is a way to escalate privilege.

Permissions are not what keeps an agent safe. They answer whether an action was allowed, and cannot
catch an agent that did seven permitted things and left the process broken. That is Part 6's job, and
it does not care whether the actor was a person.

Something that does what it was told on a schedule is not an agent. That is a command the application
issues, and it needs no identity of its own. An agent is something that decides what to do.

## 4.4 Where a permission actually stops something

A grant is a decision recorded in one place and enforced in several: at the command entry point, at
the stream, in the database role, in the scope of a secret, and at admission when a workload is
deployed. A grant that cannot be turned into a refusal somewhere is a catalogue entry, not a control.

A fact is never authorized — it already happened. Preventing it means refusing the command.
Controlling who sees it means the subscription, or dropping the field from the fact altogether.

**The workload is the trust boundary**: its own artifact, its own runtime, its own credentials, its
own compartment of the database. Boundaries between processes *inside* one workload are a modularity
mechanism the compiler enforces, not a security one. Code sharing a runtime is one trust domain, and
nothing here pretends otherwise — which is why the categories in §2.1 matter and why a split has
triggers rather than being cosmetic.

---

# Part 5 · Operation

**What this area is for.** To get a workload running somewhere real, with what it needs, without
anyone handing it a production password — and then to change it, move it and end it without
surprises.

## 5.1 What a workload asks for

Every workload carries an `ehos.yaml`: a short declaration of what it needs in order to run. It is
the second declaration in the system and answers a different question than the contract. The contract
is the business agreement and belongs to the process owner. `ehos.yaml` is runtime intent and belongs
to whoever builds the workload.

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

Notice what is absent: no host, no vendor, no connection string, no password, and no claim that any
of it has been granted. That is the principle in one line — **the developer declares intent, EHOS
decides policy, the runtime makes it so.**

`serves` is what makes a workload reachable at all: each entry becomes an address inside the
installation, and `public` is a request to be exposed outside it, which EHOS may refuse (§2.5). A
port the workload opens but does not declare gets no address. `health` is what the runtime checks
before a workload receives traffic, and what verification waits on before activation
([D-16](ADR.md#d-16)).

**`ehos.yaml` is a public file in the repository, so it names a secret and never carries one.** EHOS
holds the name, the scope and a reference to wherever the value actually lives — a secret manager, a
vault, an encrypted store on the client's own hardware. It does not hold the value, and neither does
the image. Before a workload starts, EHOS resolves the names it is entitled to and hands the values
to the runtime, and a workload receives only those it has both a binding and a permission for.

A secret is scoped by organization, environment, application and name, so production's
`smtp_password` and staging's are two different secrets that merely share a spelling. That is what
stops a test environment ever holding a live credential. Pinning a version makes rotation an explicit
change to `ehos.yaml`, which travels the normal path and can be rolled back, rather than a value
that silently becomes something else underneath a running application.

Rotating a secret creates a new version rather than overwriting the old one, so a workload pinned to
the previous version keeps running while the change is rolled out. And **the console is not a
password viewer**: after a value is set, a person with every permission in the system sees that the
secret is configured, which version is current and when it was last rotated — not the value. Reading
a credential back out is a different and much rarer need than setting one, and treating them as the
same operation is how a secret store becomes a shared password list with extra steps.

## 5.2 Environments, and what satisfies a need

An environment is a whole separate instance of the platform, not a flag: its own data, its own
credentials, its own policies.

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

Production is separated by resources, not only by permissions. A developer creates an environment
with one command and no review, and a migration or a bulk import in it would otherwise compete with
the company's real work for the same machine.

## 5.3 Which other applications are in an environment

Sales and Delivery are connected, so an environment holding a Delivery candidate has to hold some
Sales too. An environment is a **set of versions**, not a pointer to anything. It says which Sales it
has, one of three ways.

```mermaid
flowchart LR
    NEED["Delivery needs Sales"] --> CH{"What this environment<br/>was given"}
    CH --> M["A mock generated<br/>from Sales' contract"]
    CH --> R["The real Sales artifact,<br/>at a version you choose"]
    CH --> O["A pointer to another<br/>environment"]
    PROD[("Production")] -. "never a default,<br/>never for anything that writes" .-> O
```

**A mock** is the fast default. It is generated from Sales' contract, so it has the right shapes and
the right facts, and it needs no data and no Sales team. It will also cheerfully accept something the
real Sales would refuse, because a contract describes the shape of an exchange and not the whole of
somebody's business rules. Good for building, not for believing.

**The real artifact** is the deliberate upgrade: run the Sales image that production is running,
inside this environment, with this environment's own data. You get real behaviour and stay isolated.
This is the usual choice for an environment somebody is about to promote out of.

**A pointer to another environment** is for debugging a specific integration, and it is never silent.
Pointing at production is never a default, and never acceptable for anything that writes.

That last rule is stronger than it looks, because these systems are joined by facts and not only by
calls. A Sales candidate that published `sales.opportunity_won.v1` into the production stream would
start a real engagement and send real email to a real customer. So every environment gets its own
stream namespace, its own identities and its own bindings: a test cannot reach the real one even by
accident. The same three choices apply on a developer's laptop, which is just another environment
with a local provider.

**The version set is also what a check means.** A Delivery candidate that passed against Sales `v2`
has proved nothing about production, where Sales may still be publishing `v1` alongside it. That is
why the collision check runs again at promotion rather than being inherited from the environment the
candidate was tried in.

## 5.4 What the platform already provides

A team building Sales should be working on how the company sells, not on a user directory, a message
queue and a tracing pipeline. EHOS runs those once and every workload uses them. Three kinds, and they are used
in three different ways.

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
cache, somewhere to put files. It never says which server, which vendor or which region, and what
satisfies it is an environment's decision (§5.2). Nothing here is business-specific, and a provider
that cannot supply a kind a workload asks for means the deployment is refused rather than discovered
broken at boot.

**Platform capabilities are used through a grant, like anything else.** Identity is the clearest win:
an application does not build its own login, its own user directory or its own service accounts — it
asks the platform who is calling and what they are. The secret manager is the second: one place that
holds every credential in the company, scoped so that a name means a different secret in every
environment (§5.1). The stream, access to models and access to external systems work the same way.
Using any of these is a capability an application requests and an administrator grants, so revoking
it actually stops the application using it, rather than being a note in a policy document.

**Telemetry is joined rather than called.** EHOS runs a collector and every workload emits to it over
an open standard, with the platform injecting the attributes that tie a trace to an application, a
deployment and an environment. The point of a standard here is that no workload needs an EHOS
library to take part: a service written in Go or Python participates in the same picture as an
Elixir one.

Underneath all three is the same rule as everywhere else in this part: **a shared service is bound,
never hardcoded.** That is what lets the same workload run against a container on somebody's laptop,
a client's own server on-premises and a managed service in a data centre, without a line of it
changing.

## 5.5 How a change reaches production

**Where the artifact comes from.** A workload reaches a server as a container image: built, pushed to
a registry, pulled by the machine that runs it. Three details decide whether that chain can be
trusted.

**CI builds it, not a laptop.** An image built on a developer's machine depends on whatever that
machine had, and nobody can say afterwards who made it. CI builds from one commit and submits as the
deployment identity (§2.5), so every image in production traces back to a commit and a principal. A
local build is for working, not for shipping.

**The registry is private.** An image is the client's code. It goes to a registry the client
controls or trusts — a cloud registry, or one on the client's own premises when the servers have no
route to the internet — and the cluster holds the credential to pull from it. Which registry is an
environment's binding, not something the workload names.

**It is pulled by digest, never by tag.** A tag like `1.7` or `latest` can be moved to point at
different contents; a digest is the fingerprint of the contents and cannot. EHOS records the digest
when the candidate is verified, and everything after that — the trial, the approval, the activation
in production — refers to that digest, so what runs in production is byte for byte what was tried.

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

The whole path, from submission to production:

```mermaid
sequenceDiagram
    participant DEV as Developer
    participant CLI as ehosctl
    participant E as EHOS
    participant EPH as Ephemeral environment
    participant PROD as Production

    DEV->>CLI: ehosctl verify
    CLI->>CLI: compile · generate · check against its own contract
    CLI->>E: result + artifact + contracts + ehos.yaml
    E->>E: does it ask for more than it may have?
    E->>E: does it collide with anything already running?
    E->>EPH: start it, with a time limit
    EPH-->>DEV: a link to the running application
    DEV->>E: it works — promote it
    E->>E: the accountable role approves this version
    E->>PROD: activate the same artifact, by digest
```

The work splits in two, and neither half can do the other's job. **The project checks itself**: one
command compiles the code, generates the interfaces and asks whether the project is coherent with its
own contract. **The platform checks it against everything else**: whether it asks for more authority
than it may have, whether its surfaces collide with anything already in force, and whether the
running instance really serves the interfaces that were submitted for it. That last check is why the
project's own verdict does not have to be trusted.

Nothing is ever verified in production. A candidate starts in an ephemeral environment with a short
life, and EHOS hands back a link, so trying it and verifying it are the same event.

**Production is reached by promotion, not by deployment.** The artifact that was tried is moved into
production by its digest, byte for byte the same one. Promotion is where the accountable role
approves the changed agreement, having watched it run, and where an expanded set of permissions gets
its separate approval. The collision check runs again, because what is in force differs between
environments.

## 5.6 Changing it, and ending it

A new version travels the same path as the first one. The old version is not deleted: it is what
tells legitimate history apart from drift, so a run from March is still judged against the agreement
that was in force in March.

Ending an application is a decision with consequences the platform can show: who still depends on it,
what work is in flight, and what data has to outlive it. The record of what happened stays readable
after the software that produced it is gone.

Taking an application to another company is a fork, not a configuration. The model and the code are
pulled, reworked for that company's language and rules, and installed. Deliberately not a switchboard
of options: a reference complete enough to run unexamined produces exactly the generic software this
platform exists to be an alternative to.

## 5.7 How the platform itself is operated

`ehosctl` is to EHOS what `gcloud` is to a cloud, and the console does the same things through a
browser. Both go through the EHOS API, which is also open to a customer's own systems and to agents
through MCP. None of them has a private path: whatever the console can do, the CLI can do, and an
agent reaches the same decision a person does.

One installation holds many projects and many processes, and most are not reachable from outside at
all. EHOS decides which workloads are exposed and at what address, so "where does Sales live" is a
platform answer rather than something each team arranges for itself.

## 5.8 Where it physically runs

Everything above says what EHOS decides. Something still has to start containers, give them
addresses, keep them alive and stop them talking to what they may not reach. EHOS does not do that
itself: it runs on Kubernetes — k3s on a client's own servers, a managed cluster in a cloud — and
acts as an operator on it. → [D-23](ADR.md#d-23)

**The idea Kubernetes brings is desired state.** Nobody tells it "start this container on that
machine". It is told what the world should look like — this application, this version, this many
copies, reachable under this name — and it compares that with what is running, over and over, and
removes the difference. A crashed copy is replaced, a failed machine's work moves elsewhere, a new
version replaces the old one copy by copy, and a manual change is undone on the next pass. Repair
is not a command anyone issues; it is what converging on the target looks like.

**EHOS speaks business, the cluster speaks infrastructure, and an operator translates.** Kubernetes
can be taught new kinds of object, and EHOS teaches it three: an environment, an application and a
deployment. The governance plane writes those and nothing else. The operator reads them and
produces the cluster's own objects, and the cluster runs them.

```mermaid
flowchart LR
    GOV["Governance plane<br/>writes: environment ·<br/>application · deployment"] --> OBJ[("EHOS objects<br/>in the cluster")]
    OBJ --> OP["Operator<br/>translates"]
    OP --> K["Namespaces · workloads · addresses ·<br/>network rules · secrets · entry points"]
    K --> RUN["The cluster runs them<br/>and keeps them running"]
    RUN -. actual state .-> OP
    OP -. reports .-> GOV
```

| EHOS concept | What the operator makes of it |
| --- | --- |
| Environment | A namespace, with a resource quota. An ephemeral one carries its expiry and is removed when it runs out |
| Workload | A workload with a fixed number of copies, pinned to the verified digest, with readiness checks ([D-16](ADR.md#d-16)) |
| Its address | A stable in-cluster name, handed to dependants as a binding. No workload knows it runs on Kubernetes |
| Isolation between environments | Network rules that deny everything by default and allow traffic only inside the environment |
| A grant to call another application | A network rule allowing exactly that caller to reach exactly that callee |
| Exposure to the outside ([G-19](ADR.md#g-19)) | An entry-point route generated from the registry, with its certificate |
| Outbound traffic ([G-1](ADR.md#g-1)) | Egress rules derived from the declared external dependencies. Rules by domain name need a network layer that supports them |
| Runtime identity ([G-2](ADR.md#g-2)) | A short-lived, audience-bound workload token that the callee verifies locally against the cluster's published keys (§6.4) |
| Secrets | A secret in the environment's namespace, filled from the configured backend. EHOS keeps the name, scope and reference (§5.1) |
| A database need | A schema and a user on the production or the non-production instance ([D-08](ADR.md#d-08)), injected as a binding |

What exists in EHOS 0.1.0 has these names in the cluster, for a release named `ehos`. The operator
makes nothing from the objects yet; it reports that it saw them.

| In this document | In the cluster |
| --- | --- |
| The environment, application and deployment objects | `EhosEnvironment`, `EhosApplication`, `EhosDeployment`, version `v1alpha1` in API group `ehos.empowered.house`, all in namespace `ehos-system` ([D-28](adr/0028-cluster-api.md)) |
| The governance plane | Deployment and service account `ehos-governance`. Its Role allows EHOS objects in `ehos-system` and nothing else, not their status, and its pods carry no service account token ([D-26](adr/0026-one-image-two-roles.md)) |
| The operator | Deployment, service account and Role `ehos-operator`. It reads EHOS objects, writes their status, holds a leader-election lease and records events. It opens no port |
| EHOS's own database | The CloudNativePG cluster `ehos-governance-db`, reached over TLS verified against its CA ([D-29](adr/0029-distribution-chart.md)) |

**The part facing the world never touches infrastructure.** The governance plane serves the console,
the API and agents, which makes it the most exposed component in the system, so it may write EHOS
objects and nothing else — no containers, no secrets, no network. The operator holds the narrow
cluster permissions, only in namespaces EHOS manages, and opens no port. Admission is the last line
and holds even against a faulty operator: only images from the allowed registry, nothing
privileged, nothing mounted from the host. A compromised console can at worst write a wrong desired
state, which is recorded; it cannot reach the machine.

**It keeps the promise of §6.4 without extra work.** The cluster keeps running what it was last told
to run when the governance plane, the operator or even the cluster's own control plane is down. Only
changes stop. The loop that compares desired with actual state, which [G-20](ADR.md#g-20) found no
block owning, is the thing Kubernetes is.

**Kubernetes stays a detail of the runtime provider.** A developer writes `ehos.yaml` and never a
Kubernetes manifest. The day cluster concepts leak into `ehos.yaml`, the same workload stops running
unchanged on a laptop, on-premises and in a cloud. `kubectl` is break-glass access, and a manual
change inside a namespace EHOS manages is overwritten on the operator's next pass.

**On-premises and cloud differ only in bindings.** The operator, its objects, admission and network
rules are the same everywhere. What changes is what satisfies a need: a database run in the cluster
or a managed one, a bundled entry point or the cloud's load balancer, local token keys or the cloud's
workload identity. That is the second axis in [What must stay replaceable](#what-must-stay-replaceable)
— configuring an implementation, not swapping it.

**How EHOS is delivered: three layers, three lifecycles.**

```mermaid
flowchart TB
    L0["0 · The cluster<br/>installed once per server"]
    L1["1 · The EHOS distribution<br/>installed once, upgraded by EHOS version"]
    L2["2 · The client's applications<br/>arrive through EHOS, every day"]
    L0 --> L1 --> L2
```

The distribution is one versioned package. It holds everything the platform needs before the first
application exists: the definitions of EHOS's cluster objects, the governance plane, the operator,
the telemetry collector, admission and permission rules, the data services with their production and
non-production instances, certificates and the entry point, and the production environment, which
is created once at onboarding. A version of EHOS pins the digest of every component in it, so
"EHOS 1.4" always means the same set of software, and an installation without a route to the
internet receives the same package with its images alongside.

What varies between installations is configuration of the installation, not of any application: the
domain, the registry, where telemetry is sent, the identity provider, and which optional components
are on — a durable broker when a pilot needs one, for instance.

**The client's applications never become part of that package.** Payroll and Delivery reach the
cluster through EHOS — verified, approved, written as a deployment object, realised by the
operator — and their teams never see the distribution or its configuration. This is what keeps the
two lifecycles independent: upgrading EHOS replaces its own components while every application keeps
running, because their objects are in the cluster and the new operator takes them over; deploying an
application never involves whoever looks after the platform.

**Platform components are workloads like any other.** EHOS is one product and several workloads in
its own namespace. The telemetry collector is one of them, deliberately not a sidecar of the
governance plane: a sidecar serves the one pod it lives in, and the collector serves every workload
in the installation. Tied to the governance plane it would also fail with it, at exactly the moment
telemetry is most needed (§6.4). The operator gives each workload the collector's address and the
attributes that tie its telemetry to an application, a deployment and an environment (§5.4); where
the collector sends it is a binding of the installation, not a choice any workload makes. Because
export is asynchronous, a collector outage loses telemetry and nothing else.

Installing the distribution is a package installation at first. Later only a minimal bootstrap need
be installed that way — the object definitions and the operator — with the operator managing the
rest of the platform the way it manages client applications, which is where [D-14](ADR.md#d-14)
points: EHOS built by using it.

**What it costs.** Whoever installs and maintains a client's EHOS has to be able to look after a
cluster, and with delivery through partners ([D-20](ADR.md#d-20)) that is the largest cost of this
choice. k3s itself uses memory a small on-premises server notices. And Kubernetes knows nothing about
meaning: contracts, approvals, conformance and grants remain EHOS's job, and migrations remain the
application's.

---

# Part 6 · Evidence

**What this area is for.** To answer the question the whole platform exists for, and to put the
answer in front of the person who can do something about it.

## 6.1 What gets recorded

Every fact a process produces goes into the application's own log, written in the transaction that
changed the state, in the same words the contract uses. It stays as long as the business needs it to,
because "was the invoice that was due in March ever issued?" has to keep having an answer long after
March.

Every governed action leaves a separate record: who asked, what they asked for, under which contract
version, and whether it was allowed. Refusals included.

One correlation identifier follows a single piece of business work across every application that
touched it. It exists from the first commit and cannot be added later, because the facts already
written will not have it.

## 6.2 Declared against observed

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

Six outcomes, and collapsing any of them into "fine" or "broken" is how the report stops being read.
"Nothing has run yet" is not "it ran and was fine". "Work is still waiting" is not "the step was
skipped". The three that look alike from a distance — never attempted, attempted and failing, and
still queued — need three different people to do three different things.

The comparison reads the application's own log and nothing else. The stream keeps facts long enough
for consumers to catch up, which is a different job and a much shorter horizon — evidence that
expires on somebody else's retention policy is not evidence.

## 6.3 Who gets told

Who receives a finding follows from how the rule was written, not from a field someone filled in.

A rule the code decides produces a **developer's defect**. A step only a human may perform produces a
**process failure**, and that goes to the process owner. A process names an accountable role rather
than a person, because a report addressed to someone who left is a report nobody reads.

This is the one check in the system that never blocks anything. A conformance breach is a finding,
never a failed build — the moment it fails a build, people start shaping the log to keep the build
green, and the evidence stops being evidence.

## 6.4 When something breaks

**EHOS configures the path. It is not on it.** It decides what is exposed, at what address, with
which credentials and which grants — and then a call from a person, or from one application to
another, goes straight to the application that serves it. Putting a proxy in the middle would make
every business operation in the company depend on a control plane that, in a self-hosted
installation, may be a single machine.

That is not a preference, it is what makes the rest possible. The authorization decision already
happens at the command entry point, inside the application. A fact is already written into the
application's own database in the same transaction as the state change. Neither needs anything from
EHOS at the moment it happens.

Two things have to be true for that to hold, and they are requirements on every workload rather than
nice properties: a caller's credential is **verified locally**, against a key the workload already
holds, instead of by asking EHOS about every request — and the grants a workload enforces are
**delivered to it when it starts**, not looked up per call. The cost is paid honestly: a revoked
grant takes effect when the credential expires or the workload is told, not instantly.

```mermaid
flowchart TB
    A["The governance plane is down:<br/>registry · grants · deployment"] --> A1["Every application keeps serving.<br/>Nothing new can be deployed, granted<br/>or created."]
    B["The stream is down"] --> B1["Producers commit normally.<br/>Facts wait, consumers catch up."]
    C["A declared external<br/>system is down"] --> C1["The run is suspended, not in breach.<br/>The rule was not broken."]
    D["One consumer is down"] --> D1["Everyone else continues.<br/>Its work waits for it."]
```

Every row has the same shape: what was already agreed and already recorded keeps standing, and only
what needs a decision stops. That is what separates a platform outage from a business outage.

The first row says *the governance plane* rather than *EHOS*, and the distinction is the whole point.
EHOS also operates things that genuinely are on the path — the stream, the data services, the secret
service — and those have their own failure behaviour, which is the rest of this picture. "EHOS is
down" is not one event.

The third row matters most in practice. "We broke the rule" and "the system we depend on was down"
look identical in a log and are completely different findings — which is why every external
dependency is declared, and named after the business fact it provides rather than the vendor.

---

---

## Where the state lives

Who holds what. The governance plane holds decisions and the record of them, the execution plane
holds business data, and neither reads the other's store directly.

| State | Owner | Lives in | Retention | Notes |
| --- | --- | --- | --- | --- |
| Contract versions and their declared surfaces | Process owner; registered by the platform | Application repository; registry holds the version in force | Every version that was ever in force | The approved artifact ([D-17](ADR.md#d-17)) |
| Approvals of a contract version | **Open** ([G-17](ADR.md#g-17)) | — | Must outlive the version | The authority claim depends on this |
| Specification digests, artifact digests | Governance | Governance database, per deployment | Life of the deployment record | Binds a running artifact to a verified surface |
| Dependency graph | Governance | Derived from declarations and active deployments | Recomputed | Enterprise reasons across it ([D-20](ADR.md#d-20)) |
| Desired state, deployments, verification results | Governance | Governance database | Full history, for audit | Status machine in [Lifecycles](#the-four-things-with-a-lifecycle) |
| Principals, credentials, grants | Governance | Governance database | Grants outlive deployments | Scoped application × environment × capability |
| Audit records | Governance | Governance database | Longest retention in the system | Permitted *and* denied ([Security model](#44-where-a-permission-actually-stops-something)) |
| Business tables | The owning process | Its own schema, one database user per project | The business decides | No cross-schema access (P-3) |
| Domain event log | The owning process | Same schema, same transaction | The application decides, because the question "was the March invoice ever issued?" must stay answerable | Conformance reads this and nothing else |
| Outbox rows | The owning process | Same schema | Until published, then prunable | P-2 |
| Inbox / processed events | The consuming process | Its own schema | Long enough to make a redelivery a no-op | [D-04](ADR.md#d-04) |
| Command receipts | The owning process | Its own schema | Long enough for the caller's retry window | Idempotency of commands |
| Conformance results and reports | **Open** ([G-18](ADR.md#g-18)) | — | Evidence for an auditor, so long | Must carry engine version *and* contract version ([G-12](ADR.md#g-12)) |
| Secret values | The backend, never EHOS | The configured backend | Rotation policy | EHOS stores metadata, scope and a reference |
| Telemetry | Platform operator | Collector | Operational, short | Correlated to a deployment |

**Correlation.** One business process spanning two applications is traceable only if an identifier is
present in both logs, so correlation identifiers exist from the first commit and cannot be added
later (P-7). A fact carries the correlation of the work it belongs to and the causation of the
command that produced it.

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
thing run ([ARCHITECTURE.md §4](ARCHITECTURE.md#55-how-a-change-reaches-production)). It attaches to a version, and correcting something means correcting the contract
and regenerating every rendering of it ([D-17](ADR.md#d-17)). A contract version is what separates
legitimate historical behaviour from drift, so superseded versions are never deleted.

The commit records who changed the contract and what the diff was. The approval records that a named
role agreed to the change, and it is a different fact with a different author: a merge is a
developer's judgement about code, and this product's claim rests on a business role's judgement about
meaning. Where that second fact is stored is still **open** ([G-17](ADR.md#g-17)), but [ARCHITECTURE.md §4](ARCHITECTURE.md#55-how-a-change-reaches-production) now says when
it is created.

### Deployment

`pending → verifying → verified → trialled → approved → activating → active → superseded`, with
`failed` reachable from any pre-active state and `rolled_back` from `active`. An ephemeral deployment
stops at `trialled` and expires there.

Each state is a distinct answer to "what is running, and what was checked", and a failed verification
has to be tellable from a failed activation. Two of the states earn their place from [ARCHITECTURE.md §4](ARCHITECTURE.md#55-how-a-change-reaches-production):
`verified` is what puts a candidate on the list of things that could be promoted, and `approved` is
where the accountable role's signature attaches. The same artifact digest carries through all of
them, which is what makes promotion a state change rather than a second build.

### Environment

`requested → provisioned → active → expired → destroyed`. Production never expires; an ephemeral
environment carries a time limit and is removed when it runs out.

Who may create which type is policy rather than code. Production is created once, during onboarding.
A permanent non-production environment is created by an application administrator. An ephemeral one
is created by any developer or by CI, with no review at all, and that is why the resource argument in
[D-08](ADR.md#d-08), rather than the access argument, decides where production data lives.

### Grant

A grant is created by approval, scoped to application × environment × capability, and is not a global
property of an application ([D-10](ADR.md#d-10)). Revocation must take effect on retrieval, not only at the
next deployment: [PE-09](REQUIREMENTS.md#pe-09) requires demonstrating that revoked access prevents
further retrieval. The path by which a revocation reaches a running workload is not designed.

## What must stay replaceable

What must be replaceable without touching the contract or the evidence plane. Each ships exactly one
reference implementation in v1 and a behaviour contract; a seam with no second implementation is a
guess, so each names how it will be proven (P-11).

| Seam | v1 reference | Proven by |
| --- | --- | --- |
| Identity provider | Local token minting | A second implementation behind the same protocol before the pilot goes live |
| Runtime provider | k3s, with EHOS as an operator ([§5.8](#58-where-it-physically-runs)) | The same operator on a managed cloud cluster, differing only in bindings |
| Data service provider | Shared PostgreSQL, schema per application × environment | An external, platform-unmanaged database bound to an application |
| Secret backend | File-backed, environment-scoped | Interface exercised by a second backend |
| Event transport | Transactional outbox plus an in-process relay | A durable broker behind the same publish/subscribe contract |
| Model gateway | One provider | A second provider under the same usage and access policy |
| Integration gateway | Direct adapter | Contract named after the business fact, never the vendor |

Two seam rules apply outside the table. An adapter is named after the business fact rather than
the vendor, so that a conformance check can distinguish "we broke the rule" from "the system we
depend on was down" (P-12). And swapping an implementation is separate from configuring one: these
are two axes, and collapsing them is what makes a platform impossible to move between a laptop,
on-premises and cloud. → [REQ-09](REQUIREMENTS.md#req-09)

## What holds across all six areas

Nine properties. Everything else is implementation, and any component that breaks one of these is
wrong however well it works.

1. A state change and the fact it produces are written together, or neither is.
2. Nothing is declared twice. Capabilities, interfaces, diagrams and permissions are all derived from
   the contract, so there is no second copy to drift.
3. No application reads another's data directly. It asks, through a governed entry point.
4. Every surface — console, CLI, agent, frontend, a client's own script — reaches the same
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
| Why a choice was made, and what it beat | [ADR.md](ADR.md#decisions) |
| What is still undecided, and what it blocks | [ADR.md](ADR.md#known-gaps) |
| What could turn out to be untrue | [ADR.md](ADR.md#bets) |
| The product, its users and their jobs | [VISION.md](VISION.md) |
| What must be true to deliver it | [REQUIREMENTS.md](REQUIREMENTS.md) |
| How each requirement gets proven | [TESTING.md](TESTING.md) |
| What gets built, in what order | [ROADMAP.md](ROADMAP.md) |
| A worked two-application example | [examples/bounded-contexts.md](examples/bounded-contexts.md) |
