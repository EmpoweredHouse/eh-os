# Components and interfaces

<!-- generated: concept components-and-interfaces -->

**Maturity:** [Built](../../evidence/stage-13.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-72](../../adr/0072-the-design-system-is-a-library-ehos-design-kept-in-ehos-tools.md), [D-86](../../adr/0086-the-design-system-s-source-holds-component-stylesheets-and-ehos-design-ships-the-components-built-on-them.md), [D-91](../../adr/0091-every-component-releases-the-same-way-and-says-which-interfaces-it-produces-and-accepts.md), [D-92](../../adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md), [D-123](../../adr/0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md), [D-157](../../adr/0157-the-empoweredhouse-icon-is-in-ehos-design-and-the-console-and-generated-applications-show-it-as-their-browser-icon.md), [D-159](../../adr/0159-eh-os-s-developer-tools-are-a-mix-application-of-their-own-that-a-production-build-does-not-contain.md), [D-180](../../adr/0180-the-data-tunnel-s-wire-is-one-package-in-ehos-tools-ehos-tunnel-that-the-data-gateway-eh-os-s-tests-and-ehosctl-share.md), [D-210](../../adr/0210-an-application-s-adapter-talks-to-its-bus-proxy-in-json-over-http-under-v1-with-a-batch-to-publish-a-long-poll-per-durable-consumer-and-an-opaque-acknowledgement.md), [D-214](../../adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md)

**Known gaps:** [G-8](../../ADR.md#g-8)

<!-- /generated -->

EHOS is several components, kept in three repositories and released on their own. They never meet
through each other's internals. Each one produces or accepts named, versioned **interfaces**, and
that is the whole of what joins them.

![The components across their repositories: in ehos-tools, ehosctl, the installation code, the application template and the design system; in eh-os, EHOS, which draws graphs with ehos_contract's ehos_contract_graph; in a client's repository, an application with ehos_contract inside it; numbered connectors for what crosses between them](../img/platform.svg)

## The components

| Component | Repository | What it is | Who uses it |
| --- | --- | --- | --- |
| `ehos` | eh-os | One image that starts in nine roles, and the chart that installs them. The **governance plane** and the **operator** decide and act. The others are the **egress proxy**, the **keeper**, the **data gateway**, the **data relay**, the **bus proxy** ([what carries the events](../system/event-bus.md)), the **MCP server** ([AI assistants](../authority/assistants.md)) and, planned, the role `ei` ([what leaves to a recipient](../authority/recipients.md)) | People in the console; `ehosctl`; each application's workload |
| `ehosctl` | ehos-tools | The command line: one binary for the developer and the **installation administrator** | Developers and installation administrators |
| `ehos_platform` | ehos-tools | The code that makes a server and installs or upgrades EHOS on a cluster | `ehosctl`; eh-os's developer tools, for the local cluster and the server check |
| `ehos_app` | ehos-tools | The **application template** a new application is made from and kept current with | Developers, through `ehosctl init` |
| `ehos_design` | ehos-tools | The design system: colours, type, components, the icon | The console and every application |
| `ehos_tunnel` | ehos-tools | What a data session's tunnel sends over the network ([D-180](../../adr/0180-the-data-tunnel-s-wire-is-one-package-in-ehos-tools-ehos-tunnel-that-the-data-gateway-eh-os-s-tests-and-ehosctl-share.md)) | The data gateway and `ehosctl` |
| `ehos_bus` | ehos-tools | An application's adapter to its bus proxy | An application that publishes or subscribes |
| `ehos_contract` and its packages | ehos_contract | The contract engine, the credential verifier, the application's routes, and `ehos_contract_graph`, which draws contracts' graphs | Inside every business application's workload; the console, for `ehos_contract_graph` |

EHOS depends on three of the others at run time, each by a released version: `ehos_design`,
`ehos_tunnel` and `ehos_contract_graph`. Its tests also use `ehos_bus`, and its developer tools use
`ehos_platform`. None of them depends on EHOS
([D-92](../../adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md)).
The developer tools are a Mix application of their own that a production build does not contain, so
EHOS's image has neither the tools nor `ehos_platform`
([D-159](../../adr/0159-eh-os-s-developer-tools-are-a-mix-application-of-their-own-that-a-production-build-does-not-contain.md)).
The console and the applications share one look because both take it from `ehos_design`
([D-72](../../adr/0072-the-design-system-is-a-library-ehos-design-kept-in-ehos-tools.md)). The look
of a shared component is defined in the design system's source, beside the colours and type, and
copied into `ehos_design` unchanged; `ehos_design` ships the components built on it, keyboard
included, so a consumer takes the look and the behaviour at one version
([D-86](../../adr/0086-the-design-system-s-source-holds-component-stylesheets-and-ehos-design-ships-the-components-built-on-them.md)).
The console's own visual design, beyond what it takes from the design system, is still open
([G-8](../../ADR.md#g-8)).

## The interfaces

An interface is named `<name>/vN`. A document carries its name and version inside it, and an API
carries its version in its address
([D-91](../../adr/0091-every-component-releases-the-same-way-and-says-which-interfaces-it-produces-and-accepts.md)).

| Interface | Produced by | Accepted by | What crosses |
| --- | --- | --- | --- |
| `ehos.api` | EHOS | `ehosctl`, an application's workload | Everything a person does outside the console, and a workload's reading of the people directory and its question what they may do |
| `ehos.yaml` | The developer, from the application template | EHOS | What a workload needs in order to run |
| `ehos.manifest` | `ehos_contract` | EHOS | What an application offers, its capabilities and roles, and what it needs, from its `ehos.yaml` |
| `ehos.credential` | EHOS | `ehos_contract` | Who is calling, and what their roles grant |
| `ehos_contract.api` | `ehos_contract` | `ehosctl` | A command or a query called from the terminal |
| `ehos.bus` | EHOS's bus proxy | `EhosBus`, the application's bus adapter, from ehos-tools' `ehos_bus` | A batch of events to publish, the next events of a durable consumer, and their acknowledgements ([the reference](../../bus-proxy.md); [D-210](../../adr/0210-an-application-s-adapter-talks-to-its-bus-proxy-in-json-over-http-under-v1-with-a-batch-to-publish-a-long-poll-per-durable-consumer-and-an-opaque-acknowledgement.md)) |
| `ehos.bundle` | `ehos_contract` | EHOS | The index of a build, `bundle.json`: each file a deployment of one image takes, by its size and SHA-256 ([the reference](../../bundle.md)) |
| `ehos_contract.graph` | `ehos_contract` | EHOS | The graph document of a domain, a contract or a process module, with a deployment or a build. The console draws [the landscape](../system/landscape.md) from it ([D-123](../../adr/0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md)) |
| `ehos.assistant` | `ehos_contract` | EHOS | The capabilities that an application opens to AI assistants, with a deployment or a build ([AI assistants](../authority/assistants.md)) |

Each release also describes itself, in a `release.json` that `ehosctl` and the installation code
read ([releases and compatibility](releases-and-compatibility.md)). An installation describes itself
at `GET /api/v1`, from the code that runs: what it produces, what it accepts
and which routes it serves. What it accepts lists every version that EHOS reads of `ehos.yaml`,
the application manifest, a bundle's index, the graph document and the assistant document.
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
  [ehos_contract](https://github.com/EmpoweredHouse/ehos_contract).

Part of [Platform and ecosystem](../platform.md).
