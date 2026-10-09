# EHOS

Software your company owns, can change safely, and can verify against the business intent it approved.

[Vision](docs/VISION.md) · [Architecture](docs/ARCHITECTURE.md) · [Detail](docs/ADR.md) · [Building EHOS](docs/BUILDING.md) · [Roadmap](docs/ROADMAP.md) · [Requirements](docs/REQUIREMENTS.md)

![EHOS platform overview: people, agents and API clients use governed operations across domain apps, backed by evidence, knowledge, provider gateways and durable business memory.](.github/assets/ehos-platform-overview.png)

> **Status: EHOS 0.4.0, the people directory from Stage 11 of the [roadmap](docs/ROADMAP.md), on the first installation outside the local cluster from Stage 10; Stage 9 (browser sign-in) is in progress.** People sign in to the console and to applications, roles are bound there, and EHOS deploys an application built on `ehos-contract` by digest into an environment it makes on Kubernetes, with a database, an address and a certificate, reports its status back and undoes what is changed by hand. The application accepts or refuses the credentials EHOS issues, keeps serving while EHOS is stopped, and names the company's people as EHOS holds them once a people manager agrees. The capabilities below describe the intended product, and the completion gates in the specification remain **not run** until a stage produces evidence for them.

## What is EHOS?

EHOS is the governed runtime intended to keep company-owned software faithful to authorized business intent. Its central question is: **does the deployed software still do what the company agreed it should do?**

We provide mechanisms to codify the semantic model of a process, use it to build software, validate its contract against the rest of the system, and observe whether its critical moments occurred. The model captures business meaning, responsibilities, rules, exceptions and expected outcomes in a business-readable, versioned contract.

The business process owner approves the meaning and remains accountable for the outcome. A technical owner is responsible for architecture, security, maintainability and material technical change. Developers, implementation partners and AI tools can produce the code; the company retains ownership of its process, data, domain model, code and improvement loop.

The platform capabilities in this repository support that purpose: domain-owned applications, explicit contracts, governed operations and durable evidence. People, applications and AI agents act within assigned authority.

## What you should be able to do

Four core capabilities define the intended platform:

1. **Codify a process's semantic model and turn it into code.** Describe business concepts, responsibilities, rules, operations and events in explicit contracts. Use that model to drive validation and scaffolding, with developers implementing and reviewing the business behavior.
2. **Validate the contract against the rest of the system.** Check a new or changed contract against existing capabilities, event schemas, versions and dependent processes. Make incompatibilities and their impact visible before activation.
3. **Observe whether critical process moments occurred.** Define the business events, transitions and conditions that matter in the process contract, then compare them with execution evidence. Show whether those moments occurred as expected, which assertions were violated and where expected behavior has not been observed, tied to the relevant contract version.
4. **Provide productized event-driven architecture — EDA 2.0 (streaming/data-centric).** Make streams of business facts and their data contracts a platform capability that applications use to cooperate and build derived views. Provide shared mechanisms for event publication and consumption, schema validation, permissions, durable delivery and traceability, while each domain retains ownership of its authoritative data.

These capabilities also let you:

- **Give agents useful, bounded authority.** Let an agent invoke approved capabilities, retrieve permitted context and request a human decision when required.
- **Change the system with its dependencies in view.** Check proposed application changes against contracts and the processes that rely on them.
- **Reuse an application.** Package it for another deployment, validate its configuration and apply that company's policies.

## Why EHOS exists

### Keep the business agreement visible as software changes

A company needs software shaped around how it works. As its processes evolve and more code is produced, the people responsible need a way to establish whether the deployed system still implements the agreement. The approved contract provides that reference, including the rules and exceptions that would otherwise remain in conversations or people's heads.

### Reveal the gap between intended and observed behavior

A system can remain healthy while a required part of a process never runs. EHOS is intended to compare declared behavior with implementation and execution evidence: which paths are missing, which have never been exercised since deployment, which observed transitions were never declared, and which assertions real runs violate. Contract versions make it possible to distinguish legitimate historical behavior from drift.

### Give responsible owners evidence for safe change

Before a material change, the technical owner and process owner need to understand its impact and authorize it. After deployment, they need evidence that the intended behavior occurred. The product direction connects intent, contracts, tests, approvals, deployments and runtime evidence, with explicit authority and a reviewed way to stop or reverse a change. This responsibility remains regardless of which person, partner or AI tool wrote the code.

## Getting started

You need [Docker](https://docs.docker.com/get-started/get-docker/) (Docker Desktop, OrbStack or Colima) and [asdf](https://asdf-vm.com/guide/getting-started.html). Every other tool, and its exact version, comes from `.tool-versions`.

```bash
asdf plugin add erlang
asdf plugin add elixir
asdf plugin add kubectl
asdf plugin add k3d
asdf plugin add helm
asdf plugin add kubeconform
asdf plugin add helm-docs
asdf plugin add opentofu
asdf install
mix setup
mix phx.server
```

`mix setup` checks the machine first (`mix ehos.doctor`), starts PostgreSQL from `docker-compose.yml`, and prepares the database and assets. EHOS then runs at [localhost:4000](http://localhost:4000). `mix test` runs the suite. `mix ehos.cluster up` runs EHOS the way it runs in production, on a local Kubernetes cluster at [https://ehos.localhost](https://ehos.localhost); both loops are described in [DEVELOPMENT.md](docs/DEVELOPMENT.md). How code, tests and decisions are expected to look is in [CONTRIBUTING.md](CONTRIBUTING.md).

## Start here

**Understand the product:** read the [vision](docs/VISION.md), then the [reference workflow](docs/examples/bounded-contexts.md).

**Review the design:** read the [architecture](docs/ARCHITECTURE.md), then [the detail](docs/ADR.md) and the [requirements](docs/REQUIREMENTS.md).

**Install it on a server:** follow [Installing EHOS on a server](docs/INSTALLING.md), from an empty cloud account to an application serving.

**Begin implementation:** read [Building EHOS](docs/BUILDING.md) and the [roadmap](docs/ROADMAP.md). The rules for code, tests and decision records are in [CONTRIBUTING.md](CONTRIBUTING.md); decisions from `D-24` on are in [docs/adr/](docs/adr/README.md).

Setup, run and test commands will be documented when implementation makes them reproducible. Example APIs and package names in the specifications are proposed interfaces.

## Building with evidence

Work in short loops: decide, build, use and correct. Keep purpose, decisions and evidence in the repository so people and agents can continue from the same context.

Each milestone should end with working behavior and evidence tied to the tested build. Acceptance exercises the platform through supported user and developer interfaces. Failed, blocked and unrun checks stay visible; thresholds are not lowered to make a build pass.

## Open contracts and licensing

The proposed open-source scope includes contracts, SDK, reference runtime, conformance tests, baseline authorization and observability, and example applications. Enterprise modules would use those same versioned contracts.

No license has been selected. Licensing, pricing, trademark and redistribution terms remain founder decisions; see the [open-source and commercial boundary](docs/VISION.md#open-source-and-commercial-boundary).
