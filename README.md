# EHOS

[![Latest release](https://img.shields.io/github/v/release/EmpoweredHouse/eh-os)](https://github.com/EmpoweredHouse/eh-os/releases/latest)
[![CI](https://github.com/EmpoweredHouse/eh-os/actions/workflows/ci.yml/badge.svg)](https://github.com/EmpoweredHouse/eh-os/actions/workflows/ci.yml)
[![License: Elastic License 2.0](https://img.shields.io/badge/license-ELv2-blue)](LICENSE)

EHOS is a platform for the software that a company builds and owns. It deploys, secures, records
and connects the applications of the company, so that the company does not build these functions
again for each application.

EHOS is a Phoenix application in Elixir that runs on Kubernetes. It is the console, the API and the
operator of the cluster. Each application gets PostgreSQL, sign-in through EHOS, and access from AI
assistants through MCP.

> [!IMPORTANT]
> **EHOS is before version 1.0.** Applications in production use run on it. It does not yet back
> up databases to object storage, and a server on AWS or OVHcloud is not yet proven.
> [What it does not do yet](docs/INSTALLING.md#what-it-does-not-do-yet) has the full list.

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
2. The team, or an AI agent, generates an application around the contract with `ehosctl`.
3. EHOS deploys the application to an ephemeral environment with sample data. People try it there.
4. The process owner approves the promotion of the version to production.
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

- **Access from the contract.** The engine derives a capability from each command and query.
  A person binds people to the roles of an application in the console.
- **One directory of people.** People sign in to the console and to each application through EHOS.
- **A record of each decision.** Each application records each allowed and each refused request.
- **Events between applications.** EHOS refuses a promotion that stops an event that another
  application uses.
- **A map of the applications.** The console shows the applications of an environment, their
  contracts and the events between them.
- **Environments.** A pull request can get an ephemeral environment of its own.
- **Databases.** Each application gets PostgreSQL, in the installation or from a cloud provider.
- **Logs and data.** People read the logs of an application, and open its data, through EHOS.
- **AI assistants.** A person uses an application from an AI assistant, such as Claude, through
  MCP. The person signs in as themselves. The assistant can use only the capabilities that the
  contract opens to assistants and that the person has.
- **A command line.** `ehosctl` does what the console does.

Planned next:

- EHOS compares what a contract declares with what the application does.
- Applications reach AI models through a gateway of EHOS.
- A company turns a requirement, such as one of ISO 13485, into a control that EHOS applies.

[The architecture](docs/ARCHITECTURE.md) shows how real each part is, and
[the roadmap](docs/ROADMAP.md) shows what comes next.

## Who is EHOS for?

| Reader | What EHOS gives |
| --- | --- |
| A process owner | Software that follows the process of the company, and a record of what occurred |
| A developer or a partner | A template, a contract language and a platform, so the work is only the business logic |
| An administrator | One place to control who can do what in each application |
| An operator | One place to deploy, promote, read logs and repair |

## Try EHOS

You need [mise](https://mise.jdx.dev) and Docker. You do not need Erlang or Elixir: `ehosctl`
carries its own runtime.

1. Install `ehosctl`:

   ```bash
   mise use -g github:EmpoweredHouse/ehos-tools
   ```

2. Generate an application and prepare it:

   ```bash
   ehosctl init shop
   cd shop
   mix setup
   ```

   `init` takes about 2 minutes. It ends with the next steps of the new project.

3. Continue with
   [step 3 of the golden path](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/golden-path.md#3--the-database-and-the-gates).
   It takes this project to an application deployed on EHOS and in use. Its step 0 says what you
   need first: an installation of EHOS and an account on it.

To install EHOS on a server of your own, follow
[Installing EHOS on a server](docs/INSTALLING.md). From an empty account on Oracle Cloud or GCP to
an application that answers, it takes about 25 minutes.

## Develop EHOS

You need [Docker](https://docs.docker.com/get-started/get-docker/) and
[asdf](https://asdf-vm.com/guide/getting-started.html). The file `.tool-versions` gives every other
tool and its version.

```bash
for plugin in erlang elixir kubectl k3d helm kubeconform helm-docs opentofu; do asdf plugin add "$plugin"; done
asdf install
mix setup
mix phx.server
```

`mix setup` checks the machine, starts PostgreSQL and prepares the database. EHOS then runs at
<http://localhost:4000>. `mix test` runs the tests. `mix ehos.cluster up` runs EHOS as it runs in
production, on a local Kubernetes cluster. [DEVELOPMENT.md](docs/DEVELOPMENT.md) describes both.

Read [CONTRIBUTING.md](CONTRIBUTING.md) before your first pull request. It gives the rules for code,
tests, commits and decision records.

## Documentation

| If you want to | Read |
| --- | --- |
| Understand the product | [Why EHOS](docs/why-ehos.md), [the vision](docs/VISION.md), [a reference workflow](docs/examples/bounded-contexts.md) |
| Review the design | [The architecture](docs/ARCHITECTURE.md), [the decision records](docs/adr/README.md), [the requirements](docs/REQUIREMENTS.md) |
| Run EHOS on a server | [Installing EHOS on a server](docs/INSTALLING.md) |
| Use the command line or the API | [EHOS's API and `ehosctl`](docs/ehosctl.md) |
| Change EHOS | [How EHOS is built](docs/BUILDING.md), [CONTRIBUTING.md](CONTRIBUTING.md) |
| See what changed | [The changelog](CHANGELOG.md) |

## Community and support

- Ask a question or share an idea in [GitHub Discussions](https://github.com/EmpoweredHouse/eh-os/discussions).
- Report a bug or propose a function in [a new issue](https://github.com/EmpoweredHouse/eh-os/issues/new/choose).
- Report a vulnerability privately, as [SECURITY.md](SECURITY.md) says. Do not open a public issue.
- [SUPPORT.md](SUPPORT.md) says what to include, and what support to expect.
- [The code of conduct](CODE_OF_CONDUCT.md) applies in each of these places.

## License

EHOS is fair-code under the [Elastic License 2.0](LICENSE). You may read, run, change and
distribute it, and build a business around it. You may not provide EHOS to others as a hosted or
managed service without an agreement with EmpoweredHouse. You may not remove or work around the
license check. EHOS is source-available, not open source as the Open Source Initiative defines it.

Community, which is free, has everything that one team needs. An Enterprise license adds the
features that an organization needs around them.

`ehosctl`, the application template, the design system and `ehos_contract` are under the Apache
License 2.0. The code that they put into your application is yours.

- [Licensing EHOS](docs/licensing.md) answers what a company, a partner and a contributor may do.
- [The trademark policy](TRADEMARKS.md) says how you may use the names EHOS and EmpoweredHouse.
- [The contributor license agreement](CLA.md) is what you sign before your first contribution.
