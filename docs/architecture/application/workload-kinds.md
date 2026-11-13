# Kinds of workload

<!-- generated: concept workload-kinds -->

**Maturity:** [Decided](../../ADR.md#d-19) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-19](../../ADR.md#d-19), [D-22](../../ADR.md#d-22), [D-64](../../adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md), [D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md)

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

A **utility service** is an application of another kind
([D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md)):

- **It says what it is.** Its `ehos.yaml` says `kind: service`, and may not ask for a database, the
  people directory, mail, sign-in, a host outside the installation, another utility service or a
  public entry. It is not the frontend or the mail sender of this page's table, and it is given
  no egress: a frontend as a workload of its own is not designed.
- **It has a manifest with nothing to offer.** `ehosctl` writes the manifest from `ehos.yaml`
  alone, with no capability and no role, so its repository needs no Elixir.
- **It is deployed and promoted as an application is.** One copy runs in an environment, and the
  applications there share it. A person with the administrator role approves its promotion, or a
  person whom one binds the process owner role on it.
- **An application reaches it only by a service agreement.** The application asks in its
  `ehos.yaml`, a person who may deploy the service agrees, and the network rules admit only the
  pods of the applications that have one. The network rules are the only guard: the call carries
  no credential and no TLS, and the node reaches every pod whatever the rules say.

What runs today: EHOS deploys only business applications. A deployment needs an application manifest
that offers at least one capability and one role, which eh-os-contract generates from contracts, so
a workload with no contract can be deployed only by writing an application manifest by hand, and EHOS cannot tell
it from an application.

## What is not built

- **A utility service.** There is no kind anywhere in EHOS: no field, no check. EHOS refuses a
  manifest that offers no capability or no role, eh-os-contract writes no manifest for a project
  with no contracts and `ehosctl` writes none, and nothing is a service agreement. Inside an environment every workload reaches every other.
- **A utility service in another application's ephemeral environment.** Not designed: only the
  application that owns an ephemeral environment is deployed there, so a pull request preview is
  to run without the services it asks for.
- **A frontend over several applications.** Pages that call other applications live in one
  application's workload and name the others, each of which agrees first. A frontend as a workload
  of its own is not designed: a utility service serves no public entry and signs nobody in ([D-64](../../adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md);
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
