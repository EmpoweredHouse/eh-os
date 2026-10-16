# Glossary

The words EHOS's architecture uses, each with one meaning ([D-106](../adr/0106-the-architecture-is-described-in-three-levels-as-its-parts-and-their-maturity-and-everything-else-is-linked.md)).
When another document in this repository uses one of these words, it means this. The console and
`ehosctl` print these words and no others for these things, and a diagram's parts are named with
them ([D-107](../adr/0107-architecture-diagrams-are-svg-files-generated-by-mix-from-hand-laid-sources-and-skinned-by-ehos-design.md)).

A word a person can confuse is never shown alone:

- a person reads "role binding" or "resource binding", never "binding";
- "installation administrator", never "administrator" for the person who runs an installation;
- "environment template" or "application template", never "template";
- "sign-in agreement" or "people agreement", never "agreement" for either; "the agreement", alone,
  is the area of what the business decided.

A diagram's labels are held to these words and to this list
([D-107](../adr/0107-architecture-diagrams-are-svg-files-generated-by-mix-from-hand-laid-sources-and-skinned-by-ehos-design.md)).

What a refusal says to a person is in [refusals.md](../refusals.md).

## The words

| Word | What it means here |
| --- | --- |
| **Contract** | The business agreement for one process, expressed as Elixir modules in the application's repository and versioned. eh-os-contract's skills draft it from the workshop material, a developer corrects it, and the process owner approves each version. Not an OpenAPI file; those are generated from it. |
| **Process** | One business process, with one contract and one process owner. Several can live inside one workload. |
| **Process owner** | The person accountable for a process: they approve its contract. The approval of a promotion of an application to production is held by the process owner role, bound to people on the application, on one of its production environments or on the whole platform, and by the administrator of the whole platform, so an application of several processes has one set of approvers ([D-105](../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)). |
| **Command** | An intention to change something. Declared in the contract, because a command is where a rule is decided and where a fact is born. |
| **Query** | A request for current state. Declared in the contract beside the commands, so reading is granted like acting ([D-73](../adr/0073-a-capability-names-a-command-a-query-or-a-recording.md)); it changes nothing and creates no fact. |
| **Recording** | A fact a person observed rather than decided, such as a visitor arriving, declared in the contract and entered by whoever its declaration names ([D-73](../adr/0073-a-capability-names-a-command-a-query-or-a-recording.md)). |
| **Fact** (event) | Something that already happened, recorded in the application's own log in the same transaction that changed the state. |
| **`ehos.yaml`** | The file in a workload's repository saying what it needs from the platform in order to run: a database, secrets, what it serves and how its health is checked, whether people sign in to it, whether it reads the people directory, and the seed for an ephemeral environment. It declares intent, never a grant and never a hostname; what an application offers, its capabilities among it, comes from its contract ([D-51](../adr/0051-ehos-yaml-is-defined-by-ehos.md)). Not called a manifest: an OCI image manifest and the application manifest already use that word. Its fields are in [ehos-yaml.md](../ehos-yaml.md). |
| **Application manifest** | The document an application submits to say what it offers: its capabilities and its roles, generated from its contracts, never edited by hand. Each environment runs one version of it ([D-32](../adr/0032-application-manifest.md)). Its schema is [manifest.md](../manifest.md). |
| **Interface** | A named, versioned format or API that one component produces and another accepts, such as `ehos.api/v1`, `ehos.yaml`, `ehos.manifest`, `ehos.credential/v1` or `eh_os_contract.api/v1`. Each release says which it produces and accepts ([D-91](../adr/0091-every-component-releases-the-same-way-and-says-which-interfaces-it-produces-and-accepts.md)). |
| **Release** | One version of one component, tagged, with its changelog as its notes and a `release.json` saying what it produces and accepts. A release of EHOS also carries what installs it: its image, chart and server modules, each by digest or checksum ([D-91](../adr/0091-every-component-releases-the-same-way-and-says-which-interfaces-it-produces-and-accepts.md), [D-92](../adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md)). |
| **Capability** | A grantable permission over one command, query, recording or subscription of an application, named `<application>.<name>`. Derived from the declaration, never written by hand ([D-73](../adr/0073-a-capability-names-a-command-a-query-or-a-recording.md)). |
| **Platform capability** | A capability over EHOS itself, named `ehos.<name>`: registering and deploying applications, managing environments, resources, secrets, people and role bindings, reading logs and the audit record ([D-31](../adr/0031-roles-and-the-union-credential.md)). |
| **Role** | A named set of capabilities of one application, declared by that application, never authored in the console ([D-31](../adr/0031-roles-and-the-union-credential.md)). EHOS declares its own platform roles the same way. |
| **Role binding** | A principal, a role and a scope: one application in one environment for an application role; the platform, one application, or one application in one environment for a platform role ([D-31](../adr/0031-roles-and-the-union-credential.md)). Never called just a binding. |
| **Grant** | A capability given to somebody through a role binding: an application's capability for one application in one environment, a platform capability at the scope its role binding names. Never a property of the principal itself. |
| **Credential** | What a principal presents to prove who it is and what its roles grant: a signed token for one application in one environment, which the application checks without asking EHOS, or for EHOS's own API. It lasts ten minutes ([D-33](../adr/0033-credential-format-and-keys.md)). |
| **Principal** | Anything that can act and be held to it: a person, an agent, a workload principal or a deployment identity. An application acting for a person beyond what that person's own credential allows is not designed yet ([D-07](../ADR.md#d-07), [G-3](../ADR.md#g-3)). |
| **Person** | A human EHOS knows by an email address, invited by someone who may, who signs in to the console and to applications through EHOS. Disabled rather than deleted, so the record keeps naming them. |
| **Agent** | A principal a person owns, bound roles like a person, never beyond what its owner holds when it acts ([D-47](../adr/0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)). |
| **Workload principal** | An application in one environment acting as itself, not for a person: it signs in with its own key and reads, for example, the people directory once a person who manages people agrees ([D-81](../adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)). |
| **Deployment identity** | An application's own principal for deploying from its pipeline in one GitHub repository; an application may trust several. A person who may both deploy the application and manage its role bindings trusts the repository; a run there exchanges GitHub Actions' token for a ten-minute credential that acts for the person who started the run, never beyond what they hold and not once they are disabled, and reaches only that application's ephemeral environments, which it names after the application ([D-110](../adr/0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md), [D-114](../adr/0114-a-disabled-person-is-not-permitted-a-pipeline-is-refused-at-the-plug-as-deployment-identity-and-names-its-environments-after-its-application.md)). |
| **Sign-in agreement** | A person who may deploy application B agrees, in one environment, that people signed in to application A may use B too. It lasts until it is withdrawn ([D-70](../adr/0070-an-application-s-side-agrees-to-another-s-pages-on-its-environment-tab-and-the-agreement-lasts-until-withdrawn.md)). |
| **People agreement** | A person who manages people agrees that one application, in one environment, may read the people directory ([D-81](../adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)). |
| **Workload** | Anything EHOS deploys: a business application, a utility service, or a frontend. Only the first has a contract ([D-19](../ADR.md#d-19)). |
| **Application** | A workload with a contract, registered in EHOS by its application manifest and named as a DNS label (`my-shop`). The same application runs in several environments, one version of its manifest in each. |
| **Application template** | The `ehos_app` installer from ehos-tools, which `ehosctl init` runs to create an application and which the application keeps, so running it again upgrades the project. |
| **Installation** | One EHOS and everything it runs, for one company: its cluster, its environments and its people ([D-08](../ADR.md#d-08)). `ehosctl` talks to one installation at a time. |
| **Installation administrator** | The person who makes an installation's server and installs and upgrades EHOS on it, with the cloud's, the server's or the cluster's own access rather than with roles in EHOS ([D-79](../adr/0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md)). Never called the operator ([D-109](../adr/0109-the-person-who-runs-an-installation-is-its-installation-administrator-and-operator-names-only-ehos-s-role.md)). |
| **Environment** | A part of an installation where applications run with their own data, credentials and policies: production, or ephemeral. A production environment never uses a non-production resource ([D-57](../adr/0057-several-production-environments-and-resources-apart.md)). |
| **Ephemeral environment** | An environment that belongs to one application, is made from an environment template by whoever may deploy that application, seeds itself, and is taken down whole when it expires or someone who may deploy the application removes it ([D-98](../adr/0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md), [D-100](../adr/0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md)). |
| **Environment template** | What an installation keeps for making ephemeral environments: the resource bindings they get, the seed profile, the quota and limits within the installation's ceiling, and each application's defaults for its secrets there ([D-98](../adr/0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md), [D-103](../adr/0103-an-application-s-secrets-are-managed-through-a-capability-of-their-own-held-by-its-administrators-and-a-secret-in-use-is-not-deleted.md)). |
| **Deployment** | One image of an application, pinned by digest, put into one environment with one version of its manifest. The cluster refuses one whose image is not pinned ([D-28](../adr/0028-cluster-api.md)). |
| **Candidate** | A deployment that is running in an ephemeral environment belonging to its application, which may be promoted ([D-105](../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)). |
| **Promotion** | The only way to production: the same image digest and manifest as a candidate, requested by someone who may deploy, and approved by the application's process owner ([D-105](../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)). |
| **Resource** | Something real that satisfies a kind of need, such as a PostgreSQL instance, registered in EHOS and serving either production or non-production environments ([D-54](../adr/0054-resources-bindings-and-a-schema-with-two-roles.md)). |
| **Resource binding** | Which resource an environment uses for a kind of need, by default or for one application, from which EHOS gives the application its own schema with an owner and a runtime role ([D-54](../adr/0054-resources-bindings-and-a-schema-with-two-roles.md)). Never called just a binding. |
| **Secret** | A value an application needs that a person supplies, such as an SMTP password, declared by name in `ehos.yaml`, kept in OpenBao in the installation, and given to the workload that resolves it; no interface of EHOS returns one ([D-99](../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md), [D-103](../adr/0103-an-application-s-secrets-are-managed-through-a-capability-of-their-own-held-by-its-administrators-and-a-secret-in-use-is-not-deleted.md), [D-104](../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md)). |
| **Governance plane** | The EHOS role that serves the console, the API and agents, holds the governance database, signs people in, and writes EHOS's cluster objects. It holds no permission over infrastructure: in the cluster it writes only those objects, and it writes secrets' values to OpenBao without reading them ([D-26](../adr/0026-one-image-two-roles.md), [D-90](../adr/0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md)). |
| **Operator** | The EHOS role that reads those objects and produces the cluster's own: namespaces, workloads, addresses, network rules, secrets. It opens no port. Never a person: the person who runs an installation is its installation administrator, and `ehos.platform_operator` is a role a person is bound, called "the platform operator role" ([D-109](../adr/0109-the-person-who-runs-an-installation-is-its-installation-administrator-and-operator-names-only-ehos-s-role.md)). |
| **Governed plane** | What `ehosctl` does through EHOS's API, as the person signed in, decided and recorded by EHOS like the console ([D-87](../adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)). |
| **Platform plane** | What `ehosctl` does outside EHOS's API, with the cloud's, the server's or the cluster's own access: making a server, installing and upgrading EHOS. It holds no credential of EHOS's, and no command of it reads or writes an application's data, though the access it acts with reaches every database ([D-87](../adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)). |
| **Conformance** | The comparison of what the contract declared against what the log observed. **Drift** is the difference: behaviour that was never declared, or declared behaviour that stopped. |

## How real a part is

Each concept and each part of a diagram carries one of these badges
([D-106](../adr/0106-the-architecture-is-described-in-three-levels-as-its-parts-and-their-maturity-and-everything-else-is-linked.md)).
[maturity.yml](maturity.yml) holds them.

| Badge | What it means |
| --- | --- |
| **Built** | Runs today: all of its work is merged. |
| **Building** | Under way: a plan's step is in progress, and some of it may be merged. |
| **Decided** | An accepted record decides it; nothing of it is built yet. |
| **Planned** | Its design is described, in a plan, a ROADMAP section or a proposed record, but no accepted record decides it. |
| **Idea** | Only mentioned, with no design yet: a line in ROADMAP or a plan's open questions. |
| **Open** | A known gap, G-xx in [ADR.md](../ADR.md). |
| **Interim** | Qualifies Built: what runs today departs from the target, and a record names how. |

A concept of any badge may also cite gaps (G-xx): what is known to be missing from it, which its
page says.
