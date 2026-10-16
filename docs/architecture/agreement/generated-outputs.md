# What is generated from a contract

**Maturity:** [Built](../../evidence/stage-6.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-11](../../ADR.md#d-11), [D-12](../../ADR.md#d-12), [D-17](../../ADR.md#d-17)

The contract is the artifact; everything else is made from it, again, whenever it changes, and is
never edited by hand ([D-17](../../ADR.md#d-17)). What is made falls into three groups: what holds the application's
own code to the contract, what other people and systems read, and what EHOS reads.

## What holds the code to the contract

- **The structure.** When the application compiles, eh-os-contract turns each contract into the
  shapes of its commands, facts, states and queries, and into a behaviour for each unit, reaction
  and query that the application's own code must implement. They are never files, so they cannot
  be edited.
- **The checks.** A contract that breaks its own rules, or reaches into another's, does not compile.
- **The tests.** Each scenario of a contract becomes a test, and property tests run every history
  the contract allows against the code.

Generated and written code are kept apart: the code a person writes implements what was generated,
and a decision is written to pass its scenarios ([D-11](../../ADR.md#d-11)).

## What others read

Computed from the compiled contract while the application runs:

- **its API's description**, as OpenAPI, and the facts it publishes, as AsyncAPI;
- **the model and its graph**, for tools that draw the process;
- **renderings for people**: pages for developers, and pages for the process owner in their own
  words.

The routes a command, a query and a recording are reached at are derived from the contract too.

## What EHOS reads

Only the [application manifest](application-manifest.md). The application's pipeline generates it
from the contracts and the `ehos.yaml` of the same commit as the image, and it is submitted with the
image when it is deployed. EHOS reads no API description: nothing compares the running image's
specifications with its manifest yet, which is the verification a promotion still lacks
([promotion](../operation/promotion.md#what-stays-interim)).

## What is not generated

- **The client others call an application through.** One generated client, used by the command
  line, agents and frontends alike, is decided and not built; `ehosctl` calls an application's
  routes generically ([D-12](../../ADR.md#d-12)).
- **The decisions themselves.** A decision is written by a person, or by an agent with eh-os-contract's
  skills, to pass its scenarios; it is not generated one at a time with its example as its test, as
  D-11 describes.
- **Migrations.** An application writes its own; eh-os-contract brings only its own tables.

## Where what runs falls short

- **Regenerating is not checked in an application.** Nothing derived is committed, so there is
  nothing to compare, and nothing tests that the generator gives the same output twice.
- **The application template does not serve the API descriptions**; an application that wants them
  mounts eh-os-contract's web package itself.

## Where the detail is

The generator and its outputs: eh-os-contract's own documentation. What the pipeline runs:
[the application template](../platform/application-template.md).

Part of [The agreement](../agreement.md).
