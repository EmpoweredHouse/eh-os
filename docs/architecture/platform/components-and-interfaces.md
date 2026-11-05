# Components and interfaces

<!-- generated: concept components-and-interfaces -->

**Maturity:** [Built](../../evidence/stage-13.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-72](../../adr/0072-the-design-system-is-a-library-ehos-design-kept-in-ehos-tools.md), [D-86](../../adr/0086-the-design-system-s-source-holds-component-stylesheets-and-ehos-design-ships-the-components-built-on-them.md), [D-91](../../adr/0091-every-component-releases-the-same-way-and-says-which-interfaces-it-produces-and-accepts.md), [D-92](../../adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md), [D-157](../../adr/0157-the-empoweredhouse-icon-is-in-ehos-design-and-the-console-and-generated-applications-show-it-as-their-browser-icon.md), [D-159](../../adr/0159-eh-os-s-developer-tools-are-a-mix-application-of-their-own-that-a-production-build-does-not-contain.md)

**Known gaps:** [G-8](../../ADR.md#g-8)

<!-- /generated -->

EHOS is several components, kept in three repositories and released on their own. They never meet
through each other's internals. Each one produces or accepts named, versioned **interfaces**, and
that is the whole of what joins them.

![The components across their repositories: in ehos-tools, ehosctl, the installation code, the application template and the design system; in eh-os, EHOS, which draws graphs with eh-os-contract's eh_os_contract_graph; in a client's repository, an application with eh_os_contract inside it; numbered connectors for what crosses between them](../img/platform.svg)

## The components

| Component | Repository | What it is | Who uses it |
| --- | --- | --- | --- |
| `ehos` | eh-os | One image in two roles, the **governance plane** and the **operator**, with a third, the **egress proxy**, and the chart that installs them | People in the console; `ehosctl`; each application's workload |
| `ehosctl` | ehos-tools | The command line: one binary for the developer and the **installation administrator** | Developers and installation administrators |
| `ehos_platform` | ehos-tools | The code that makes a server and installs or upgrades EHOS on a cluster | `ehosctl`; eh-os's own local cluster and tests |
| `ehos_app` | ehos-tools | The **application template** a new application is made from and kept current with | Developers, through `ehosctl init` |
| `ehos_design` | ehos-tools | The design system: colours, type, components, the icon | The console and every application |
| `eh_os_contract` and its packages | eh-os-contract | The contract engine, the credential verifier, the application's routes, and `eh_os_contract_graph`, which draws contracts' graphs | Inside every application's workload; the console, for `eh_os_contract_graph` |

EHOS depends on two of the others, `ehos_design` and `eh_os_contract_graph`, by a released
version, and its developer tools on a third, `ehos_platform`, the same way. None of them depends
on EHOS
([D-92](../../adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md)).
The developer tools are a Mix application of their own that a production build does not contain,
so EHOS's image has neither the tools nor `ehos_platform`
([D-159](../../adr/0159-eh-os-s-developer-tools-are-a-mix-application-of-their-own-that-a-production-build-does-not-contain.md)).
What runs today differs: the tools are still in eh-os's `lib/`, and the image contains them and
`ehos_platform` until step 2 of
[elixir-code-standards.md](../../plans/elixir-code-standards.md) moves them.
The console and the applications share one look because both take it from `ehos_design`
([D-72](../../adr/0072-the-design-system-is-a-library-ehos-design-kept-in-ehos-tools.md)).
The look of a shared component is defined in the design system's source, beside the colours and
type, and copied into `ehos_design` unchanged; `ehos_design` ships the components built on it,
keyboard included, so a consumer takes the look and the behaviour at one version
([D-86](../../adr/0086-the-design-system-s-source-holds-component-stylesheets-and-ehos-design-ships-the-components-built-on-them.md)).
The console's own visual design, beyond what it takes from the design system, is still open
([G-8](../../ADR.md#g-8)).

## The interfaces

An interface is named `<name>/vN`. A document carries its name and version inside it, and an API
carries its version in its address
([D-91](../../adr/0091-every-component-releases-the-same-way-and-says-which-interfaces-it-produces-and-accepts.md)).

| Interface | Produced by | Accepted by | What crosses |
| --- | --- | --- | --- |
| `ehos.api` | EHOS | `ehosctl`, an application's workload | Everything a person does outside the console, and a workload's reading of the people directory |
| `ehos.yaml` | The developer, from the application template | EHOS | What a workload needs in order to run |
| `ehos.manifest` | `eh_os_contract` | EHOS | What an application offers, its capabilities and roles, and what it needs, from its `ehos.yaml` |
| `ehos.credential` | EHOS | `eh_os_contract` | Who is calling, and what their roles grant |
| `eh_os_contract.api` | `eh_os_contract` | `ehosctl` | A command or a query called from the terminal |

Decided in [D-123](../../adr/0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md), and being built ([Stage 16](../../plans/stage-16-the-landscape-of-applications.md)): EHOS will accept a second interface from `eh_os_contract`, beside the manifest,
`eh_os_contract.graph`, each domain's graph document, submitted with a deployment, and will
draw it with `eh_os_contract_graph`, a package of eh-os-contract's. EHOS depends on that package
already, pinned by the commit of eh-os-contract's tag as `ehos_design` is by ehos-tools', though no
page a person reaches draws with it yet
([the landscape of applications](../system/landscape.md)).

Each release also describes itself, in a `release.json` that `ehosctl` and the installation code
read ([releases and compatibility](releases-and-compatibility.md)). An installation describes itself
at `GET /api/v1`, from the code that runs: what it produces and accepts, and which routes it serves.
Nothing in it is a number kept by hand, except the oldest `ehosctl` it requires and the versions of
the two interfaces that carry none on the wire.

## What holds

- A component reaches another only through an interface. A change to one that keeps its interfaces
  needs nothing from the others.
- What an installation accepts is read from the installation, never assumed from a version number
  ([releases and compatibility](releases-and-compatibility.md)).
- EHOS never inspects an application's code. It reads the application's declarations and its
  image's digest, and runs the image without looking inside it.

## Where the detail is

- The interfaces' versions and their fields: [releases.md](../../releases.md#interfaces),
  [ehos-yaml.md](../../ehos-yaml.md), [manifest.md](../../manifest.md).
- Each component's own documentation, in
  [ehos-tools](https://github.com/EmpoweredHouse/ehos-tools) and
  [eh-os-contract](https://github.com/EmpoweredHouse/eh-os-contract).

Part of [Platform and ecosystem](../platform.md).
