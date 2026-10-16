# The application template

**Maturity:** [Built](../../evidence/stage-6.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-51](../../adr/0051-ehos-yaml-is-defined-by-ehos.md), [D-56](../../adr/0056-what-a-workload-is-given-at-start.md)

A new application starts from the **application template**, `ehos_app` in ehos-tools, which
`ehosctl init` runs. The application keeps it. So what EHOS expects of an application is written
once, in the application template, rather than copied by hand into each project, and a project takes a later
version by running its installer again.

## What the application template gives an application

- An `ehos.yaml`, the file in which the workload says what it needs
  ([D-51](../../adr/0051-ehos-yaml-is-defined-by-ehos.md)).
- `eh_os_contract`, which generates the application manifest from the contracts, checks each
  caller's credential, and serves the application's routes.
- A runtime configuration that reads exactly what EHOS gives a workload when it starts
  ([D-56](../../adr/0056-what-a-workload-is-given-at-start.md)), and listens where its `ehos.yaml` says.
- A CI that builds the image, pinned by its digest, and keeps the manifest beside it, ready to deploy.
- The design system, so its pages look like the console.

## Taking a later version

The project points at a later release of the application template and runs its installer again.
The installer decides from what the project already has. It changes only the sections it manages,
marked as its own, and never a file the developer wrote, so a second run changes nothing. A newer
release of it is announced by `ehosctl`, from the project's lockfile
([releases and compatibility](releases-and-compatibility.md)).

## What holds

- What crosses into EHOS is the application's declarations and image, never its code.
- What a workload is given at start is the same for every application, because every application
  reads it through the same application template.

## Where the detail is

The application template's files and options: ehos-tools'
[`ehos_app` documentation](https://github.com/EmpoweredHouse/ehos-tools/tree/main/packages/ehos_app).
The path from a new application to production: the
[golden path](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/golden-path.md). `ehos.yaml`'s fields: [ehos-yaml.md](../../ehos-yaml.md).

Part of [Platform and ecosystem](../platform.md).
