# EHOS vision

This page describes the target of EHOS. [The architecture](ARCHITECTURE.md) shows how real each part is now.

## Purpose

Make business capabilities composable, governable and observable.

EHOS is a platform for turning business processes into production applications—with explicit rules, controlled access, and a traceable history of every action. It helps companies automate their back office while retaining control over business decisions and exceptions.

EHOS uses domain-driven design to describe the business explicitly: its language, responsibilities, rules, operations and events. Each bounded context owns its meaning, rules and authoritative data. EHOS makes event-driven cooperation a built-in product capability. A business change in one application can update the information and workflows used by other teams without manual transfer. Companies can build shared views across applications and connect new capabilities to relevant business history and ongoing changes. Each domain remains responsible for its own rules and authoritative data.

The initial customer is a company building an internal operating system across several teams and systems. EHOS provides a shared foundation for that system. The company defines the standards its software must comply with. EHOS provides mechanisms to express and enforce those requirements through the contracts that govern its business components.

[Why build company software on EHOS](why-ehos.md) says why a company builds its own software on EHOS instead of buying a SaaS product.

## Users and jobs

| User | Job | Evidence of value |
| --- | --- | --- |
| Business user | Complete a cross-team workflow and resolve exceptions | Completion rate, time to completion, manual interventions |
| Process owner | Define business language, rules, responsibilities and expected outcomes | Applications reflect the agreed business model; outcomes can be checked against expectations |
| App developer | Turn domain definitions into applications that cooperate through explicit contracts | Time from agreed definitions to a working application; reuse of platform capabilities |
| Person with the platform operator role | Understand the health, failures and dependencies of the platform | Context graph, correlated execution history of the platform, recovery evidence |
| Person with the administrator role | Define required standards and access policies, and configure their enforcement | Requirements are reflected in contracts and controls; violations and exceptions are visible |
| Agent builder | Let agents act within defined authority | Authorized tool execution, evaluated task quality, attributed cost |

## Product promise

Companies can build business components around their own processes and combine them into an internal operating system. Each component declares what it does, the rules it enforces and how it cooperates with other components. Shared contracts keep these capabilities governable and observable as the system evolves.

Installing an app introduces declared capabilities, ownership and policies. People with the administrator role register applications and configure access and policies. A process owner approves the promotion of an application to production. People with the platform operator role manage deployment, configuration, health and dependencies through the console. Business users use the app’s capabilities through frontend or CLI clients, inspect outcomes and resolve exceptions.

Apps share cooperation rules; they do not surrender their domain models to a universal business schema. The context of the company comes from Empowered Intelligence, a sibling product of EHOS. EHOS keeps the owning domain as the authority for each fact it makes available from that context.

## Platform principles

1. Business outcomes define success. Completing a technical action does not, by itself, demonstrate business value.
2. Domain-driven design provides the semantic model for encoding business language, processes, rules and responsibilities. This model guides the implementation of components, events and contracts.
3. Each bounded context owns its meaning, rules and authoritative data. The platform maintains an overview of the operating model and the relationships between its components.
4. Components cooperate through explicit contracts. Changes must account for the business processes and components that depend on them.
5. Shared platform services provide common capabilities, including identity management. EHOS will also provide a model gateway. Empowered Intelligence, a sibling product, builds the context of the company, and EHOS will make it available under the company's access policies.
6. Applications built from semantic domain models can be reused across deployments while preserving their explicit contracts and domain meaning.
7. The company defines its policies and compliance requirements. The platform provides mechanisms to express and enforce them through contracts.
8. People, applications and AI agents use the same governed operations, within their assigned authority.
9. Actions, decisions and outcomes are traceable, so responsible people can understand what happened and why.
10. Automation operates within explicit boundaries. Defined exceptions require a human decision.
11. Common contracts remain open and independently implementable.

## Platform capabilities

EHOS combines a semantic model of the business, reusable applications and shared platform services.

| Capability | Purpose |
| --- | --- |
| Domain and process modeling | Encode business language, rules, responsibilities and processes using domain-driven design. Use this semantic model to define components, events and contracts. |
| Operating model and change consistency | Maintain an overview of business components, processes and their relationships. Identify how proposed changes affect existing contracts and dependent processes. |
| Application development and reuse | Provide tools to transform codified semantic domain and process models into application code, including scaffolding and declared contracts. Make clear which behavior comes from the model and which requires developer implementation. Package and reuse applications across deployments. |
| Application interfaces | Provide a frontend scaffold and CLI access to application capabilities. Both interfaces consume the same declared contracts and enforce the same identity, permissions and business rules, supporting interactive work and scripted automation. |
| Governed execution and events | Execute operations through explicit contracts and coordinate components through reliable business events, with recovery and visible exceptions. |
| Identity, policy and compliance | Manage identities, permissions and approvals. Provide mechanisms to enforce company-defined policies and compliance requirements. |
| Context from Empowered Intelligence | Empowered Intelligence, a sibling product, builds the context of the company and analyzes its structured and unstructured data. EHOS will make that context available to authorized users, applications and agents, preserving its source, freshness and domain ownership. |
| Model and integration gateways | EHOS will provide controlled access to AI models and external systems through shared interfaces, with usage visibility and access policies. |
| Application deployment and lifecycle | Install, configure, update and retire applications while accounting for their dependencies and existing business data. |
| Operations and traceability | Show installed capabilities, process outcomes, execution history and exceptions so responsible people can understand and manage the system. |

Business applications implement domain-specific capabilities on this foundation. People, applications and AI agents interact with them through the same governed contracts.

The console provides application management for each person according to their roles, such as the administrator role or the platform operator role. Application frontend and CLI clients provide a coherent capability-based experience for business users.

See the [requirements](REQUIREMENTS.md) for the product priorities and initial validation examples.

## v1 experience

A company starts with one back-office process. A process owner and developer describe its business language, rules, responsibilities and interactions with other parts of the company. These definitions become explicit contracts for building or adapting an application.

The application is validated against those contracts and the company’s configured requirements before deployment. People, applications and authorized agents use its governed operations. Business events coordinate work between components, while a traceable history makes outcomes and exceptions visible.

The company can add further components and connect more processes on the same foundation, building its internal operating system incrementally.

## Scope and non-goals

EHOS supports modeling business domains and processes, building and deploying applications from those models, and coordinating business components through explicit contracts and events. The platform maintains an overview of the operating model and provides shared services for identity, model access, governance and traceability. It will make the business context that Empowered Intelligence builds available to authorized users, applications and agents.

Companies can begin with one back-office process and expand their internal operating system incrementally. Applications can be reused across deployments, with configuration and validation against each company’s requirements.

Initial non-goals:

- A universal business model that replaces each domain’s language and rules.
- A full visual workflow designer or fully autonomous application generation.
- Automatic certification of applications or the company’s operating model.
- Unrestricted execution of untrusted code or agents acting outside governed contracts.
- A public marketplace with commercial settlement.

## Success measures

Establish a baseline for each pilot and agree on targets with the company. Evaluate the capabilities EHOS enables through:

- Time from an agreed business process and its rules to a working production application.
- Time to assess and implement changes, and confidence that business processes remain consistent.
- Effort to add or change a business component and connect it to existing capabilities.
- Reduction in manual work and time to complete the selected process.
- Ability to enforce company-defined rules, access policies and compliance requirements through contracts.
- Time to understand an outcome or exception, trace the actions behind it and identify the responsible component.

## Open-source and commercial boundary

Proposed direction: open contracts, SDK, reference runtime, conformance tests, baseline authorization and observability, and example apps. Enterprise differentiation can include fleet management, supported identity integrations, policy administration at scale, deployment automation, long-term support and operational commitments.

The editions are told apart by the features a signed license names, never by a count of applications, and a feature released in Community never becomes a paid one ([D-212](adr/0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)).

Do not create a second incompatible architecture. Enterprise modules use the same versioned contracts. EHOS is fair-code: eh-os will be published under the Elastic License 2.0, which lets anyone run, change and distribute it but not provide it to others as a hosted or managed service or remove its license check ([D-211](adr/0211-eh-os-is-published-under-the-elastic-license-2-0-ehos-tools-and-ehos-contract-stay-apache-2-0-and-contributions-come-under-a-cla.md)). [Licensing EHOS](licensing.md) explains what this allows, and the [trademark policy](../TRADEMARKS.md) protects the names; pricing remains a founder decision.

## The target of EHOS

![EHOS platform overview: people, agents and API clients use governed operations across domain apps, backed by evidence, knowledge, provider gateways and durable business memory.](../.github/assets/ehos-platform-overview.png)

The picture shows the target of EHOS, with the planned functions.
