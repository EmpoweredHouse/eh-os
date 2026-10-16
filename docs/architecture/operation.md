# Operation

Getting an application running and keeping it running: what it asks for, the environments it runs in, its secrets, how it reaches production, and what the platform runs for it.

This page and its concepts are being written from the records, the plans and the code ([D-106](../adr/0106-the-architecture-is-described-in-three-levels-as-its-parts-and-their-maturity-and-everything-else-is-linked.md)).
A concept not yet written links the section of the old document, [ARCHITECTURE-legacy.md](ARCHITECTURE-legacy.md), that holds its material.

## Concepts

| Concept | Maturity |
| --- | --- |
| [What a workload asks for](operation/ehos-yaml.md) | Built |
| [Environments, and taking one down](operation/environments.md) | Built |
| [Ephemeral environments and their templates](operation/ephemeral-environments.md) | Built |
| [Resources, resource bindings and schemas](operation/resources-and-schemas.md) | Built |
| [Secrets](operation/secrets.md) | Built |
| [Promotion to production](operation/promotion.md) | Building |
| [A deployment's own identity](operation/deployment-identity.md) | Building |
| [A deployment and its lifecycle](operation/deployment-lifecycle.md) | Built |
| [The operator and EHOS's cluster objects](operation/operator-and-cluster-objects.md) | Built |
| [Logs and telemetry](operation/logs-and-telemetry.md) | Built |
| [Certificates inside an installation](operation/certificates.md) | Built |

What each badge means is in the [glossary](glossary.md#how-real-a-part-is).
