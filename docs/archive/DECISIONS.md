# Decisions to sign off — Emil / Karol meeting

**Archived.** A single-use document from before the decision records, kept so the links into it
still open. What it decided is in [ADR.md](../ADR.md) and the [records](../adr/README.md#the-records),
and the architecture in [ARCHITECTURE.md](../ARCHITECTURE.md); nothing here is current.

> A working document, single-use. It came out of a review of the discrepancies between `VISION.md`,
> `REQUIREMENTS.md`, the architectural research and the PNS prototype. It expires after the meeting:
> the resolutions move into `ARCHITECTURE.md`, `ALIGNMENT.md` and `ROADMAP.md`.
>
> Every item is a yes or a no. Open questions are at the end, separately.
> Purely technical decisions are not listed here; they are in `ALIGNMENT.md`.
> [`P-01`](#p-01)…[`P-18`](#p-18) are proposals to accept or reject, [`Q-1`](#q-1)…[`Q-4`](#q-4) are open questions.
> `REQ-xx` and `PE-xx` point to the requirements and the acceptance checks in `REQUIREMENTS.md`.

---

## A. What the product is

<a id="p-01"></a>**P-01.** EHOS is a runtime environment and a set of shared services. It is not a source of data. It is
what lets you query an application and be certain the caller had the right to do so.
*Impact:* `README.md`, which today describes EHOS through the lens of compliance — and compliance belongs to PNS.

<a id="p-02"></a>**P-02.** PNS and EHOS do not blur into one another, because they are different kinds of thing, not
because one of them sells better. PNS is a library running inside the client's runtime: the contract, the
event log, and the answer to the question of whether the system still does what was agreed. EHOS is a
separate system alongside it, with its own lifecycle, its own release and its own database, and it adds
what PNS deliberately does not do: code generation, APIs, identity, deployment, the console, compliance
and organisation-wide rules.

Compliance within a single application sits on the Community side, i.e. it is free. Enterprise starts
where a registry is needed: consistency across applications, change impact analysis, many repositories.

The free part is the promotion for the paid one. Nobody is going to trial the paid version, so the goal is
to let people try it, fall in love with it, and only then move them onto the paid tier. That is why the
trial has to be genuinely valuable rather than cut down: compliance within a single application works
fully, and for free.

*Impact:* the moment of conversion is the second application, and that has a product consequence that is
easy to miss. Adding a second application must not be made harder, because that blocks conversion. What
must be hard is keeping the two consistent without Enterprise. It also affects the name of the prototype
repository and what we build in EHOS versus in PNS.

<a id="p-03"></a>**P-03.** We distinguish two kinds of workload. A business application has processes, a contract and
compliance. A utility service — a converter, OCR, mail delivery — has no contract and gets only
identity, deployment, secrets and observability. This is what lets EHOS run workloads in any language
from the first version. The boundary: whoever publishes a business event must have a contract.
*Impact:* the multi-language promise in the sales conversation; the rule for admitting a workload to the platform.

<a id="p-04"></a>**P-04.** EHOS and the applications have separate backends and separate interfaces.
*Impact:* `REQ-14` (console UX) needs rewording. `REQ-08` (consistent frontend and CLI) stays —
see [`Q-4`](#q-4). The EHOS frontend shell drops out of v1.

|  | Backend | Interfaces |
| --- | --- | --- |
| **EHOS** | registry, identity, permissions, deployments, routing, audit | console · CLI · frontend shell *(from the second application onwards)* |
| **Application** | contract, commands, queries, event log, its own data | application frontend |
| **Alongside** | — | Shugyo |

Everything runs over the same API and the same authorisation, so no interface is privileged and there are
no back doors. The EHOS frontend shell ties navigation between applications together and only makes sense
once there is a second one. Shugyo stands alongside: it operates on the data and answers different
questions than EHOS does.

---

## B. What we promise clients

<a id="p-05"></a>**P-05.** We do not sell the speed of code generation. Every next model will beat it, and our own premise
says that code is cheap and of unknown quality. What we sell is the answer to the question of whether the
deployed system still does what was agreed. Generation exists so that writing a contract pays for itself
immediately; without that, nobody will write one.
*Impact:* the narrative for the first client meeting; the success measures in `VISION.md`, where three out
of six are currently about build speed.

<a id="p-06"></a>**P-06.** The value shows up at change time, not at build time. Someone changes the code six months
later, deploys, tests are green, monitoring is green — and the contract says the process has been broken.
That is our demo: take the pilot application, introduce a sensible-looking change, show the report. Five minutes.
*Impact:* sales material. The measurement runs on past the close of M1 rather than ending with it.

<a id="p-07"></a>**P-07.** We are aiming for a certified environment from which applications inherit compliance. Instead of
every company certifying each of its applications separately, we certify the bundle and demonstrate that
the applications running inside it meet the same standard, because the rules that enforce behaviour are
attached to the contract already at code-production time. NIS2 comes back into the sales conversation as
the main argument, not as a footnote.

This is a direction with a named risk, not a settled matter. None of us knows whether it is achievable,
and every word in that promise has legal consequences. So the first step is a consultation with someone
who certifies for a living: what has to be met, what can be inherited from the environment, and what
stays on the application side regardless. The staged version, considerably safer: step one is making it
easier for applications running on the platform to obtain certification, step two is inheritance from a
certified bundle.

One thing from the previous version stays, and it matters: we do not certify ourselves. The certificate is
issued by a certification body, and the platform produces the evidence — which obligation is tied to which
controls, and that those controls fired. The difference between "we are compliant" and "we hold a
certificate covering this and that" is the difference between a claim and a document.
*Impact:* raises compliance from a roadmap area to the main product promise; requires a consultant before
the first promise made to a client; changes the wording of `REQ-07`, i.e. policies and compliance.

<a id="p-08"></a>**P-08.** The list of uncovered obligations is part of the product, not a weakness of it. Every compliance
tool claims to cover something; almost none of them says what it does not cover.
*Impact:* `PE-07`, the check in which an administrator turns one company requirement into an enforced
control. The uncovered list becomes a delivered output, not a footnote.

<a id="p-09"></a>**P-09.** "EDA 2.0" does not promise a data platform. Events are a coordination mechanism between
applications. Historical data and current state are fetched from the owner's API. We are not building the
stream as a data product, nor an archive layer.
*Impact:* `REQ-13` (event streams and shared views) and `PE-13`, to be rewritten or removed. Milestone M6
withdrawn from the roadmap.

<a id="p-10"></a>**P-10.** We are not building configurable subsystems of the CRM kind. We are building a catalogue of
reference processes: working projects with a contract that a team forks and reworks. The reference is
deliberately incomplete — it is meant to provoke the client into correcting it, because a finished
solution is Salesforce, and what we sell is the fit. After the fork there is no upstream, and that is how
we price it.
*Impact:* `REQ-05` (reuse of models and code) and `PE-05`, from adapting a subsystem to forking a reference
process. Pricing: the reference is a starting point, not a product to be maintained at the client.

<a id="p-11"></a>**P-11.** An agent is not a differentiator by virtue of holding keys — everyone has that. The
differentiator is that we detect when an agent did seven things it was allowed to do and the process went
wrong anyway. In v1 we build the minimum: an agent with its own permissions, not exceeding the owner's.
*Impact:* the scope of `PE-01`, i.e. installing an application, configuring access and demonstrating a
denial to an agent, and the size of M2: we build the minimum, because there is no use case.

---

## C. Where we start

<a id="p-12"></a>**P-12.** M1 takes one process from workshop to production at a real client, with a real process owner on
the other side: someone who is not on the team and has no reason to read the examples out of politeness.
Which client that is is a commercial decision, not an architectural one. In parallel we develop the
mechanism internally, where the loop is short and the risk is zero. One process, not two; applications
working together is M3.
*Impact:* the start of M1. It creates a commercial dependency that did not exist before. Without a client we do not start.

<a id="p-13"></a>**P-13.** The main measure for M1 is not a working application but how many corrections the process owner
made to the examples. Thirty examples and zero corrections means nobody read them, and then we do not have
a product, only a set of tests with a signature on them. This cannot be checked on ourselves.
*Impact:* `PE-02`, the check in which a process owner and a developer encode one process and build an
application from it. A working application stops being the pass criterion.

<a id="p-14"></a>**P-14.** One EHOS installation serves one company; every client stands up their own. The platform has no
concept of a "tenant". There is no hosting model.
*Impact:* the business model. No hosting means no subscription, which is the background to question [`Q-1`](#q-1).

---

## D. Business and legal model

<a id="p-15"></a>**P-15.** Two editions, two repositories. Community is open. Enterprise is a fork of Community and
contains what an organisation needs rather than what a single team needs: SSO/SAML, consistency across
applications, change impact analysis, many repositories. The model: n8n. Compliance within a single
application stays on the Community side.

An Enterprise client gets the code. We cannot do vendor lock-in: if we stopped developing the product
tomorrow, the client must not be left with nothing. But releasing the code is not open source. Enterprise
needs its own licence, one that lets the client use and modify while prohibiting redistribution. Apache 2.0
does not do that, so Enterprise cannot be on Apache.
*Impact:* two repositories and two different licences to write; the risk of an Enterprise leak is a
contractual risk, not a technical one, and has to be addressed as such; `eh-os` today has no licence file at all.

<a id="p-16"></a>**P-16.** We sell an Enterprise licence, on a monthly subscription. The order of magnitude from the
conversation: around €3,000 for the platform rollout, plus around €2,000 for the intelligence layer, or
€5,000 for the premium version. Rollouts go through a partner network, with Appunite as the first partner:
the workshop, the installation and subsequent workflows are a partner service, not the main revenue.

We are not building fleet management for installations until someone has a fleet. The Enterprise line is
about many applications in one installation, not many installations.
*Impact:* the success measure is subscription revenue, not the number of services deals won; the partner
model requires installation and onboarding to be doable by someone outside the team, which is a far
stronger requirement on documentation and tooling than a rollout done with our own hands.

<a id="p-17"></a>**P-17.** The licence says outright that the generated code belongs to the client. Without that sentence
the client's legal department will hold up the signature. Requires legal advice before the first contract.
*Impact:* signing the first client contract. That question always comes up.

<a id="p-18"></a>**P-18.** The catalogue of reference processes goes into a separate repository on different terms;
otherwise we give away for free something we have deemed commercial.
*Impact:* repository structure. The catalogue cannot live where the engine lives.

---

## E. Questions — state after the 21 September meeting

<a id="q-1"></a>**~~Q-1. Is EHOS a product business or a differentiator for a services business?~~
Answered: a product business, open-core.** Community open, Enterprise paid, subscription revenue, rollouts
through a partner network. [`P-15`](#p-15) and [`P-16`](#p-16) above are already rewritten around that answer.
One thing is left to confirm: exactly where the Community/Enterprise line runs beyond what has already been
said — SSO/SAML, consistency across applications and many repositories on the paid side, compliance within
a single application on the free side.

<a id="q-2"></a>**Q-2. Is Shugyo meant to be the main business interface to application data?**
If so, [`P-04`](#p-04), the division of surfaces, is closed. If the EHOS console is to be a full business
interface at clients without Shugyo, we are duplicating work and need to say so.

*Partly answered at the meeting, in the part about application frontends.* We are not staying headless-only:
applications get screens, because someone has to build them anyway and Enterprise will want them. Four
things settled. The frontend is a **separate workload declared in the console** which consumes the
generated application clients, not a layer inside the application. The unit is the **product, not the
process** — a CRM is some fifty processes and is meant to have one frontend, not fifty microfrontends.
Consistency is held by a **shared design system in a separate project**, pulled in as a library; that is
the mechanism Paweł has already built once. And the **EHOS shell carries what belongs to the user rather
than to the application**: notifications, settings, navigation. The order: first one application with its
own frontend, assembling thirty or forty of them later.
*Impact:* a new decision `D-22` in `ARCHITECTURE.md`; the frontend joins M8 on the roadmap; the absence of a
design system becomes a dependency rather than cosmetics (`G-8`). What remains is the question Q-2 started
from: is **Shugyo** the business surface onto the data, or do we build it ourselves?

<a id="q-3"></a>**Q-3. Who asked for event streams and rebuildable views (`REQ-13`), and what did that person
actually need?**
The requirement has no documented need behind it from any user in `VISION.md`. Three possible answers lead
in three different directions: a report (cheap), a data warehouse (a separate product), positioning (a
change of mind in the README, not a build).

<a id="q-4"></a>**~~Q-4. Which tasks are CLI tasks?~~ Answered at the meeting: the CLI is both.**
It controls the host (`ehos deploy`, `ehos env`) and it is a full application surface
(`ehos app <name> <command>`), not just a tool for bulk and exceptional operations, as we were proposing
before the meeting.

Underneath there is one client generated from the contract. The CLI wraps it, MCP wraps the same client,
the application frontend calls it like any other consumer. That is why parity between the frontend and the
CLI is not a task to tick off — it falls out of a single generated client.

The reason is commercial, not ergonomic: a company can hand a process to a supplier and drive it from its
own systems only if the supplier's commands can be invoked. A frontend on its own does not make the
product part of somebody else's infrastructure.

*Impact:* `REQ-08` stays as currently worded, and so does `PE-08` — one check is added to it, that no
surface has a back door. `D-12` in `ARCHITECTURE.md` rewritten.

---

## Tasks outside this list

They are not product decisions, so they do not take up space above, but they have deadlines.

- **Settle the product name.** EHOS, EHS, e-HOS and HOST are all in circulation, and the repositories are
  called `eh-os` and `eh-os-prototype`. Until the name is settled, nothing further can be done.
- **Once settled, check availability and register the trademark.** The licence governs the code, the mark
  governs the name, and Apache 2.0 explicitly grants no trademark rights. In a model where the free version
  is supposed to make the client fall in love, they fall in love with something that has a name, and when
  they later go looking for the paid version they will type that name. If someone else takes it, the funnel
  leaks into another company's product. On top of that comes [`P-07`](#p-07): a certificate is tied to a
  specific, named product.
- **Add a `LICENSE` file** to `eh-os`. Without one, if the repository is public, legally nobody may use it.
