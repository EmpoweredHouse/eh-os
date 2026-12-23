# Platform and ecosystem

The components EHOS is made of, across its repositories, the interfaces between them, and how EHOS
reaches a server and stays current.

EHOS is not one program. A developer makes an application from the application template, builds it
with `ehos_contract` inside, and deploys it with `ehosctl`. An installation administrator makes a
server and installs EHOS on it with the same `ehosctl`, through the installation code. The console
and every application share one look, from the design system. Each of these is released on its own,
from one of three repositories: eh-os, ehos-tools and ehos_contract.

![The components across their repositories: in ehos-tools, ehosctl, the installation code, the application template and the design system; in eh-os, EHOS; in a client's repository, an application with ehos_contract inside it; numbered connectors for what crosses between them](img/platform.svg)

## How the parts meet

- **Only through interfaces.** A component produces or accepts named, versioned formats and APIs,
  and nothing else joins it to the others
  ([D-91](../adr/0091-every-component-releases-the-same-way-and-says-which-interfaces-it-produces-and-accepts.md)).
  An installation says at `GET /api/v1` what it produces, and which versions of `ehos.yaml` and of
  the application manifest it accepts.
- **Each released alone, judged together.** A developer's tool, an application's libraries and an
  installation are at different versions. Whether they still work together is read from the
  installation, never assumed from a version number.
- **Two planes for one tool.** `ehosctl` does most of its work through EHOS, as the person signed
  in, decided and recorded like the console. Making a server and installing EHOS are done with the
  cloud's or the cluster's own access, on a plane of their own
  ([D-87](../adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)).
- **One installer for a laptop and a server.** The code that brings EHOS up on a developer's machine
  installs it on a server too, from the release being installed
  ([D-79](../adr/0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md),
  [D-92](../adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md)).
- **The application template is kept, not copied.** What EHOS expects of an application lives in the
  application template, and a project takes a later version by running its installer again.

## Concepts

<!-- generated: area platform -->

| Concept | Maturity |
| --- | --- |
| [Components and interfaces](platform/components-and-interfaces.md) | Built |
| [Releases and compatibility](platform/releases-and-compatibility.md) | Built |
| [Installation and upgrade](platform/installation-and-upgrade.md) | Built |
| [`ehosctl` and its two planes](platform/ehosctl-planes.md) | Built |
| [The application template](platform/application-template.md) | Built |
| [Editions and licenses](platform/editions-and-licenses.md) | Building |

<!-- /generated -->

What each badge means is in the [glossary](glossary.md#how-real-a-part-is). Where what runs today
falls short of a concept, its page says how.

## Where the rest is

- Installing EHOS and deploying an application, step by step: [INSTALLING.md](../INSTALLING.md).
- Releasing a version: [releases.md](../releases.md).
- `ehosctl`'s commands: [ehosctl.md](../ehosctl.md).
- ehos-tools' and ehos_contract's own documentation, in their repositories.
