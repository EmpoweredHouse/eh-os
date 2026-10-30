# Kinds of workload

<!-- generated: concept workload-kinds -->

**Maturity:** [Decided](../../ADR.md#d-19) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-19](../../ADR.md#d-19), [D-22](../../ADR.md#d-22), [D-64](../../adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md)

<!-- /generated -->

A **workload** is anything EHOS deploys. The target has three kinds of thing EHOS knows, two of them
deployed ([D-19](../../ADR.md#d-19)):

| Kind | What it is | Contract | What EHOS gives it |
| --- | --- | --- | --- |
| **Business application** | The company's own process, built from its contract | Required | Everything: identity, deployment, environments, data, secrets, logs, and conformance |
| **Utility service** | A converter, a mail sender, an application's frontend; any language | None | Identity, deployment, environments, secrets, observability and egress, and nothing that needs a contract |
| **External system** | Something EHOS does not deploy, such as another product | None | A registered identity and grants |

The line between them is the contract: publishing an event needs one, serving requests does not. A
utility that starts recording events has stopped being a utility ([D-19](../../ADR.md#d-19)).

A **frontend** is a utility. While it serves one application it may live inside that application's
workload; when it serves several it becomes a workload of its own, registered like any other, and
shares the look of the others through the design system ([D-22](../../ADR.md#d-22)).

What runs today: EHOS deploys only business applications. A deployment needs an application manifest
that offers at least one capability and one role, which eh-os-contract generates from contracts, so
a workload with no contract can be deployed only by writing an application manifest by hand, and EHOS cannot tell
it from an application.

## What is not built

- **A workload without a contract.** There is no kind anywhere in EHOS: no field, no check. A
  utility would have no owner, approver or identity of its own, since role bindings, logs, secrets,
  ephemeral environments and promotion are all per application.
- **A frontend over several applications.** Pages that call other applications live in one
  application's workload and name the others, each of which agrees first, until EHOS deploys a
  workload without a contract ([D-64](../../adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md);
  [signing in to an application](../authority/application-sign-in.md)).
- **A check that a utility records no event.** Nothing would stop one.
- **External systems.** None can be registered, so none has an identity to call an application with.
  An application reaching out to one is a separate gap ([G-1](../../ADR.md#g-1)).

The application template makes one kind: a business application with eh-os-contract, the design
system, and an `ehos.yaml` that serves pages and signs people in
([the application template](../platform/application-template.md)).

## Where the detail is

Why a contract draws the line: [D-19](../../ADR.md#d-19). The design system: [components and interfaces](../platform/components-and-interfaces.md).

Part of [The application](../application.md).
