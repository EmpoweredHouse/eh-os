# What is generated from a contract

<!-- generated: concept generated-outputs -->

**Maturity:** [Built](../../evidence/stage-6.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-11](../../ADR.md#d-11), [D-12](../../ADR.md#d-12), [D-17](../../ADR.md#d-17), [D-123](../../adr/0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md), [D-134](../../adr/0134-a-deployment-also-carries-its-contracts-and-process-modules-graph-documents-and-the-console-opens-an-application-s-domain-from-the-landscape-drawn-from-that-deployment.md), [D-214](../../adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md)

<!-- /generated -->

The contract is the artifact; everything else is made from it, again, whenever it changes, and is
never edited by hand ([D-17](../../ADR.md#d-17)). What is made falls into three groups: what holds the application's
own code to the contract, what other people and systems read, and what EHOS reads.

## What holds the code to the contract

- **The structure.** When the application compiles, ehos_contract turns each contract into the
  shapes of its commands, events, states and queries, and into a behaviour for each unit, reaction
  and query that the application's own code must implement. They are never files, so they cannot
  be edited.
- **The checks.** A contract that breaks its own rules, or reaches into another's, does not compile.
- **The tests.** Each scenario of a contract becomes a test, and property tests try histories the
  contract allows against a unit's code, where the application writes them.

Generated and written code are kept apart: the code a person writes implements what was generated,
and a decision is written to pass its scenarios ([D-11](../../ADR.md#d-11)).

## What others read

Computed from the compiled contract while the application runs:

- **its API's description**, as OpenAPI, and the events it publishes, as AsyncAPI;
- **the model and its graph**, for tools that draw the process.

The contract is also written as pages, the one output made only when a developer asks: for developers, and for the
process owner in their own words.

The routes a command, a query and a recording are reached at are derived from the contract too.

## What EHOS reads

The [application manifest](application-manifest.md), the graph documents and the assistant document.
Only the manifest says what may be granted. The application's pipeline generates the manifest
from the contracts and the `ehos.yaml` of the same commit as the image, and it is submitted with the
image when it is deployed. EHOS reads no API description: nothing compares the running image's
specifications with its manifest yet, which is the verification a promotion still lacks
([promotion](../operation/promotion.md#what-stays-interim)).

Decided in [D-123](../../adr/0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md): each domain's [graph document](../glossary.md), submitted with a deployment beside the
manifest, from which EHOS draws [the landscape of applications](../system/landscape.md). Each
contract's and process module's comes too, and the console draws the inside of a domain from them
([D-134](../../adr/0134-a-deployment-also-carries-its-contracts-and-process-modules-graph-documents-and-the-console-opens-an-application-s-domain-from-the-landscape-drawn-from-that-deployment.md)).
The application template's pipeline sends them with each build.

Decided in [D-214](../../adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md): each application's [assistant document](../glossary.md),
submitted with a deployment beside the manifest, naming the capabilities the application opens to
AI assistants, over which [the MCP server EHOS runs](../authority/assistants.md) serves them.
ehos_contract writes it. ehos_contract carries it from v0.21.0 on. EHOS takes it with a deployment and with a build, reads
it against the manifest and keeps it with the deployment; the application template's pipeline
sends it with each build.

## What is not generated

- **The client others call an application through.** One generated client, used by the command
  line, agents and frontends alike, is decided and not built; `ehosctl` calls an application's
  routes generically ([D-12](../../ADR.md#d-12)).
- **The decisions themselves.** A decision is written by a person, or by an agent with ehos_contract's
  skills, to pass its scenarios; it is not generated one at a time with its example as its test, as
  D-11 describes.
- **Migrations.** An application writes its own; ehos_contract brings only its own tables.

## Where what runs falls short

- **Regenerating is not checked in an application.** Of what is derived, a project
  commits only `ehos_contract.lock`, the fields of its events and publications, and its pipeline
  checks that. ehos_contract can also check its pages are current, and an application made by
  the application template does not ask it to.
- **The application template does not serve the API descriptions**; an application that wants them
  mounts ehos_contract's web package itself.

## Where the detail is

The generator and its outputs: [ehos_contract's own documentation](https://github.com/EmpoweredHouse/ehos_contract). What the pipeline runs:
[the application template](../platform/application-template.md).

Part of [The agreement](../agreement.md).
