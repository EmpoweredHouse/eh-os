# EHOS

EHOS is a platform for the software that a company builds and owns. It deploys, secures, records
and connects the applications of the company, so that the company does not build these functions
again for each application.

[Why EHOS](docs/why-ehos.md) · [Vision](docs/VISION.md) · [Architecture](docs/ARCHITECTURE.md) · [Install](docs/INSTALLING.md) · [Roadmap](docs/ROADMAP.md) · [Changelog](CHANGELOG.md)

## Which problem does EHOS solve?

AI agents make it fast to write a business application. They do not make it cheaper to run one.
Each application still needs deployment, access control, a record of who did what, connections to
the other systems of the company, and monitoring.

Because of this cost, a company often buys a SaaS product. The company then pays for each user and
for functions that it does not use. It changes its own process to fit the product.

EHOS does the common work one time, for each application that the company deploys on it. The
company builds only the part of the software that is specific to its business.
[Why build company software on EHOS](docs/why-ehos.md) gives the full reason, with an example.

## How does it work?

1. A team describes one part of the business as a contract: its commands, events and queries.
   The [contract library](https://github.com/EmpoweredHouse/ehos_contract) holds the language.
2. The team, or an AI agent, builds an application around the contract from the application
   template. The application uses the design system of EHOS.
3. EHOS deploys the application into an ephemeral environment with sample data. People try it
   there.
4. The process owner approves a promotion of the version to production.
5. People, other applications and AI assistants use the application. Each one can do only what
   its roles allow.

The [glossary](docs/architecture/glossary.md) defines the words of this page.

## Which repositories make EHOS?

EHOS is made of three repositories. Each one has its own release and its own license.

| Repository | What it gives | License |
| --- | --- | --- |
| eh-os, this repository | The platform: the console, the API and the Kubernetes operator. It deploys, secures, records and connects the applications of a company. | Elastic License 2.0 |
| [ehos-tools](https://github.com/EmpoweredHouse/ehos-tools) | The tools to build on EHOS: [`ehosctl`](https://github.com/EmpoweredHouse/ehos-tools/tree/main/packages/ehosctl), the command line; [`ehos_app`](https://github.com/EmpoweredHouse/ehos-tools/tree/main/packages/ehos_app), the application template; [`ehos_design`](https://github.com/EmpoweredHouse/ehos-tools/tree/main/packages/ehos_design), the design system. | Apache License 2.0 |
| [ehos_contract](https://github.com/EmpoweredHouse/ehos_contract) | The contract language and its engine. A team describes one part of its business as commands, events and queries, and the application runs that contract. | Apache License 2.0 |

A developer generates an application with `ehosctl`, from the application template. The
application describes its business in a contract of `ehos_contract`. EHOS deploys the application
and applies what its contract declares.

## What does EHOS do now?

These functions are built and released:

- **Access from the contract.** The engine derives a capability from each command and query.
  Each application declares its roles. A person binds people to these roles in the console.
- **One directory of people.** People sign in to the console and to each application through EHOS.
- **A record of each decision.** Each application records each allowed or refused request, and
  each event. EHOS records its own decisions.
- **Events between applications.** Applications exchange events through EHOS. EHOS refuses a
  promotion that stops an event that another application uses.
- **A map of the applications.** The landscape shows the applications of an environment, their
  contracts and the events between them.
- **Environments.** Each application has production environments and ephemeral environments. A
  pull request can get its own ephemeral environment.
- **Resources.** EHOS gives each application a PostgreSQL database, inside the installation or
  from a cloud provider.
- **Logs and data.** People read the logs of an application, and open its data, through EHOS.
- **An installation on a server.** EHOS installs with one command on a server at Oracle Cloud, AWS
  or GCP, with its own Kubernetes cluster.
- **A command line.** `ehosctl` does what the console does.
- **AI assistants (MCP).** A person uses an application from an AI assistant, such as Claude,
  through the Model Context Protocol. The person signs in as themselves. The assistant can use only
  the capabilities that the contract opens to assistants and that the person has.

These functions are planned:

- **Declared against observed.** EHOS will compare what a contract declares with what the
  application does at run time.
- **Work with Empowered Intelligence.** Empowered Intelligence is a separate product that builds the context of the company and
  analyses its structured and unstructured data. EHOS and Empowered Intelligence will
  work together.
- **A gateway to AI models.** Applications will reach AI models through EHOS, which will show the
  use and apply the access rules of the company.
- **Company policies.** A company will turn a requirement, such as one of ISO 13485, into a control
  that EHOS applies.

The [architecture](docs/ARCHITECTURE.md) shows how real each part is. The status line of the
[roadmap](docs/ROADMAP.md) shows the current stage.

![EHOS platform overview: people, agents and API clients use governed operations across domain apps, backed by evidence, knowledge, provider gateways and durable business memory.](.github/assets/ehos-platform-overview.png)

The picture shows the target of EHOS, with the planned functions.

## Who is EHOS for?

| Reader | What EHOS gives |
| --- | --- |
| A process owner | Software that follows the process of the company, and a record of what occurred |
| A developer or a partner | A template, a contract language and a platform, so the work is only the business logic |
| An administrator | One place to control who can do what in each application |
| An operator | One place to deploy, promote, read logs and repair |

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

**Understand the product:** read [why EHOS](docs/why-ehos.md) and the [vision](docs/VISION.md), then the [reference workflow](docs/examples/bounded-contexts.md).

**Review the design:** read the [architecture](docs/ARCHITECTURE.md), then [the detail](docs/ADR.md) and the [requirements](docs/REQUIREMENTS.md).

**Install it on a server:** follow [Installing EHOS on a server](docs/INSTALLING.md), from an empty cloud account to an application serving.

**Begin implementation:** read [How EHOS is built](docs/BUILDING.md) and the [roadmap](docs/ROADMAP.md). The rules for code, tests and decision records are in [CONTRIBUTING.md](CONTRIBUTING.md); decisions from `D-24` on are in [docs/adr/](docs/adr/README.md).

## Building with evidence

Work in short loops: decide, build, use and correct. Keep purpose, decisions and evidence in the repository so people and agents can continue from the same context.

Each milestone should end with working behavior and evidence tied to the tested build. Acceptance exercises the platform through supported user and developer interfaces. Failed, blocked and unrun checks stay visible; thresholds are not lowered to make a build pass.

## License

EHOS is fair-code, distributed under the [Elastic License 2.0](LICENSE) (ELv2). You may read, run, change and distribute it, and build a business around it. You may not provide EHOS to others as a hosted or managed service without an agreement with EmpoweredHouse. You may not remove or work around the license check. ELv2 is one of the licenses that [faircode.io](https://faircode.io/) names. EHOS is source-available, not open source as the Open Source Initiative defines it.

`ehosctl`, the application template, the design system and `ehos_contract` are under the Apache License 2.0. The code that they put into your application is yours.

- [Licensing EHOS](docs/licensing.md) answers what a company, a partner and a contributor may do.
- [The trademark policy](TRADEMARKS.md) says how you may use the names EHOS and EmpoweredHouse.
- [The contributor license agreement](CLA.md) is what you sign before your first contribution.
