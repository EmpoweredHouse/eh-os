# EHOS architecture

EHOS is a governed platform for a company's own applications. This page is the whole of its
architecture in one sitting: the problem it answers, the approach, the parts and how they meet, and
how real each part is. Each area below has a page of its own, and each concept in it a page under
that ([D-106](adr/0106-the-architecture-is-described-in-three-levels-as-its-parts-and-their-maturity-and-everything-else-is-linked.md)).
The words in **bold** and the names in the diagrams are defined in the
[glossary](architecture/glossary.md).

## The question

A company's software drifts away from what the business agreed it should do, and nothing fails when
it happens. An invoice that should have been issued is not issued. No exception is raised and no
dashboard turns red, because there is no error for code that never ran. Tests say a module works;
monitoring says the server is up. Neither answers the question EHOS is shaped around:

> Does the deployed software still do what the company agreed it should do?

The same company also has to say who may change that software, who may act through it, and what
each of them did. EHOS answers both on the company's own infrastructure, beside its applications,
never inside their code.

## The answer, in three moves

1. **The agreement is an artifact.** What the business decided for a process is a **contract**:
   code in the application's repository, with a **process owner** who approves each version.
   Everything else that describes the application, its capabilities, its interfaces and its
   **application manifest**, is generated from the contract, so nothing is declared twice.
2. **What happens is recorded in the agreement's words.** An application built on the contract
   writes each **event** in its own log, in the same transaction as the change that produced it, in
   the vocabulary the contract declared.
3. **The two are compared, and the difference reaches someone who can act.** **Conformance**
   compares what the contract declared with what the log observed. **Drift** goes to the process
   owner, who corrects the contract or the code.

Of this loop, what runs today is the contract, the events recorded in its words, and the manifest
made from it. Nothing yet records the process owner's approval of a version, the comparison runs
inside an application only when someone asks for it, and no finding is sent to anyone
([the agreement](architecture/agreement.md), [evidence](architecture/evidence.md)).

Around that loop EHOS governs who may do what, and gets applications running and keeps them
running, so a change reaches production only as the company allows, and every decision is recorded.

## One process, from the agreement to the daily work

![A process becomes a contract, the application built around it runs as a candidate, a person approves it, and its events continue the process in a second application](architecture/img/process.svg)

The picture follows one process through all the parts. The process owner and a developer describe
it as a contract, and an application is built around that contract. EHOS runs the application in an
ephemeral environment, where people try it, and deploys it to production once the process owner has
approved its promotion. From then on people work in it, each as far as their roles allow. The
application records each event, and EHOS carries the events it publishes to the applications that
are granted them. The areas below each explain a part of this path.

## The areas

![The loop EHOS closes: the contract is compiled into an application, EHOS deploys it, what happens is recorded and compared with the contract, and the difference goes back to whoever corrects it; authority decides every action, events carry it between applications, and the platform delivers and installs all of it](architecture/img/areas.svg)

| Area | What it holds |
| --- | --- |
| [The agreement](architecture/agreement.md) | Where a contract comes from, what it declares, and what is generated from it |
| [The application](architecture/application.md) | One process running: what a workload owns, how a command runs, what it is given at start, how it is reached |
| [The system of applications](architecture/system.md) | How applications cooperate: commands, events and queries, and how an event crosses a boundary |
| [Authority](architecture/authority.md) | Who may act, the roles they are bound, the credentials they carry, and where a refusal happens |
| [Operation](architecture/operation.md) | `ehos.yaml`, environments, resources, secrets, deployment and promotion, the operator, logs |
| [Evidence](architecture/evidence.md) | What is recorded, conformance, who gets told, and what happens when something breaks |
| [Platform and ecosystem](architecture/platform.md) | The components across the repositories, their interfaces, releases and installation |
| [Across the areas](architecture/cross-cutting.md) | Where state lives, the lifecycles, the properties, the seams, the governance plane's trust boundary |

## The parts, across the ecosystem

![EHOS runs beside the client's applications: the client's application, with the ehos_contract library inside it, beside EHOS's governance plane and operator; both use shared services, and Kubernetes runs everything underneath](architecture/img/context.svg)

The picture shows two of EHOS's roles. The text below names all of them.

EHOS is one image that starts in nine roles. Two of them decide and act
([D-26](adr/0026-one-image-two-roles.md)):

- The **governance plane** serves the console and the API, signs people in, holds the governance
  database, and writes the desired state as EHOS's cluster objects. Through the cluster's API it
  writes nothing but those objects
  ([D-90](adr/0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md)),
  and it writes the values of secrets to OpenBao, which it cannot read
  ([D-99](adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)).
- The **operator** reads those objects and makes the cluster's own: namespaces, workloads,
  addresses, network rules and secrets. It opens no port.

The other seven carry, limit or end connections. None of them decides who may do what:

- An **egress proxy** carries connections to hosts outside, and admits only the hosts it is given. The
  governance plane has one, and so does each application that names hosts outside
  ([D-135](adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)).
- The **data gateway** carries the connections of a person's **data session** to the instance that
  holds an application's database
  ([reaching an application's data](architecture/operation/data-sessions.md)).
- The **data relay** stands between the gateway and the instances. An instance admits a session's role
  from the relay alone.
- The **keeper** ends the connections of a data session at its end.
- A **bus proxy** is the one way an application publishes and receives events between applications.
  The operator runs one for each application that uses events
  ([what carries the events](architecture/system/event-bus.md)).
- The **MCP server** lets a person use applications from an AI assistant, with at most the rights they
  have by hand ([reaching applications from an AI assistant](architecture/authority/assistants.md)).
- The **role `ei`** lets a **recipient** outside the installation read the views that production
  applications export, and the domain feed of each application that exports one. It is planned in
  [D-260](adr/0260-a-recipient-outside-the-installation-reads-the-views-production-applications-export-and-their-domain-feed-through-a-role-of-ehos-of-its-own-each-read-decided-and-recorded-by-ehos.md),
  which is proposed. The governance plane decides and records each read, and the application's
  engine decides each query ([what leaves to a recipient](architecture/authority/recipients.md)).

The client's applications run beside EHOS, not underneath it. Each is a **workload** of its own. A
business application has its own data and carries the contract engine. A **utility service**, such
as a converter, has neither ([kinds of workload](architecture/application/workload-kinds.md)). EHOS
reaches its people, developers and installation administrators through components released from
three repositories, each joined to the others by a named, versioned **interface**
([D-91](adr/0091-every-component-releases-the-same-way-and-says-which-interfaces-it-produces-and-accepts.md)):

| Component | Repository | What it is |
| --- | --- | --- |
| `ehos` | eh-os | The platform: the governance plane and the operator, with the egress proxy, the keeper, the data gateway, the data relay, the bus proxy, the MCP server and the role `ei` |
| `ehosctl` | ehos-tools | The command line, in two planes: the **governed plane** through EHOS's API, and the **platform plane** that makes a server and installs EHOS ([D-87](adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)) |
| `ehos_platform` | ehos-tools | The code that installs and upgrades an installation, the same for a laptop and a server ([D-92](adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md)) |
| `ehos_app` | ehos-tools | The **application template** a new application is made from and kept current with |
| `ehos_design` | ehos-tools | The design system of the console and of every application ([D-72](adr/0072-the-design-system-is-a-library-ehos-design-kept-in-ehos-tools.md)) |
| `ehos_contract` and its packages | ehos_contract | The contract engine, the credential verifier and the application's routes, inside every business application |

[Platform and ecosystem](architecture/platform.md) says how they are released, installed and kept
compatible.

EHOS has two editions, Community and Enterprise, from the one image. A signed license is to turn on
the features of Enterprise. One exists: an administrator requires a second factor of everyone
([editions and licenses](architecture/platform/editions-and-licenses.md),
[D-212](adr/0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)).

## The life of a change

![How a change reaches production: a developer changes the contract and the code; CI builds an image pinned by its digest; EHOS decides a deployment to the application's ephemeral environment, where it runs as a candidate; someone who may deploy requests its promotion, the process owner approves it, and EHOS deploys the same digest to production](architecture/img/change.svg)

A change is a commit to an application's repository. CI builds its image and pins it by
digest. The application template's pipeline also registers the build with EHOS.
From then on only that digest moves: the cluster refuses a deployment whose image is not pinned
([D-28](adr/0028-cluster-api.md)).

Nothing is tried in production first. Someone who may deploy the application deploys the image to an
**ephemeral environment** that belongs to the application, made from an **environment template**
and taken down whole when it expires
([D-98](adr/0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)).
EHOS decides each **deployment** before it happens, and records the decision either way: whether
the person may deploy there, whether a person whose manifest asks for new authority may also
register it, whether its secrets resolve, whether each of its needs is met by a **resource binding**, and whether its names
and addresses are its own. There it runs as a **candidate**, and EHOS hands back a link to try it.

Production is reached only by **promotion**
([D-105](adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)):
the same digest and manifest as a candidate, requested by someone who may deploy and approved by the
application's process owner. An installation can turn on four eyes. Then neither the candidate's
deployer nor its requester may approve it
([D-128](adr/0128-four-eyes-on-promotions-is-off-unless-an-installation-turns-it-on-and-an-installation-that-had-it-keeps-it.md)).
Rolling back is promoting a candidate built from the earlier version. What runs trusts
the trial: nothing yet checks that the image serves what its manifest declares. A pipeline may
deploy candidates as its application's **deployment identity**, with no stored secret
([D-110](adr/0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md)).
The application template's pipeline uses it to register builds where its trust accepts the run
([D-146](adr/0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md)),
and to preview a pull request when its repository turns previews on.
[Operation](architecture/operation.md) holds the rest: environments, resources, secrets, the
operator, logs and certificates.

## Who may do what

Every action is taken by a **principal**: a person, an agent a person owns, a **workload
principal** (an application in one environment acting as itself), or a **deployment identity** (a
pipeline deploying its application) ([D-07](ADR.md#d-07)). EHOS issues their identities
([D-24](adr/0024-identity-issued-by-ehos.md)), and people sign in to EHOS and, through it, to the
applications ([D-64](adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md)).

What a principal may do is a set of **capabilities**, each over one command, query or recording of
an application, derived from the contract. An application declares its **roles**; a **role
binding** gives one to a principal for one application in one environment
([D-31](adr/0031-roles-and-the-union-credential.md)). EHOS governs itself the same way, with
**platform capabilities**. A principal's **credential** is a short-lived signed token that carries
the capabilities bound to it, and an application checks it against EHOS's published keys without
asking EHOS ([D-33](adr/0033-credential-format-and-keys.md)).

So every surface, the console, `ehosctl`, an agent, an application's own pages or a company's own
script, reaches the same decision, and every decision, allowed or refused, is recorded.
[Authority](architecture/authority.md) says where each refusal happens.

## What survives failure

EHOS configures the path between people and applications, and between applications, but is not on
it ([D-14](ADR.md#d-14)). Credentials are checked where they arrive, and the cluster keeps running
what it was last told to run. So:

- **When the governance plane is down**, every application keeps serving calls that carry a
  credential. Nothing new can be deployed, granted or created. A person's session on an
  application's pages cannot be renewed, so within ten minutes they are signed out until EHOS
  returns ([D-64](adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md)), and a page
  that lists the company's people says it cannot
  ([D-81](adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)).
- **When an external system an application declared is down**, its work waits, and the record says
  the system was down rather than that a rule was broken.
- **When one application is down**, the others continue, and the work meant for it waits.

What is already agreed and recorded keeps standing; only what needs a decision stops. How EHOS
catches up with what changed while it was away is a known gap ([G-20](ADR.md#g-20)).
[When something breaks](architecture/evidence/when-something-breaks.md) has the cases.

A compromised governance plane is the case EHOS does not contain
([D-104](adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md)).
It holds the keys that sign every credential, so it can speak to any application as any person. It
can deploy a workload that is given a secret's value or a database, and read them back through
the logs it queries, though no interface of EHOS returns a value. EHOS's own record is written by
the governance plane, so it cannot be trusted for what a compromised one did. The cluster's
audit log, which an older server has once its administrator turns it on, shows what it wrote to the
cluster, under EHOS's own account ([D-264](adr/0264-the-api-server-writes-who-changed-the-cluster-to-a-file-of-its-own-without-any-content-and-ehos-s-collector-keeps-a-fixed-set-of-its-fields-in-the-security-tenant.md)). OpenBao's audit names
each path the operator reads. Its lines reach EHOS's logs, which the governance plane's credential cannot write
([D-232](adr/0232-vmauth-in-front-of-the-log-store-lets-the-collector-only-write-and-the-governance-plane-only-read-and-no-pod-holds-the-key-that-detaches-a-day.md)). What it writes itself can push the oldest out of EHOS's own store, and a workload it deploys
can fill the disk, so that no new line is kept ([D-233](adr/0233-ehos-s-own-lines-are-kept-in-a-victorialogs-of-their-own-behind-the-same-vmauth-which-sends-each-request-to-the-store-of-its-tenant.md)).
[The governance plane's trust boundary](architecture/cross-cutting/governance-plane-trust.md) says
what it reaches and what holds it back.

## The properties that never break

Any part that breaks one of these is wrong however well it works. Most are held by a mechanism that
refuses what would break it; where one holds only in part, or no test yet tries to break it, the
page on the properties says so.

1. A state change and the event it produces are written together, or neither is.
2. Nothing is declared twice: capabilities, interfaces and permissions are derived from the
   contract.
3. No application reads another's data directly. It asks, through a governed entry point.
4. Every surface reaches the same authorization decision. There is no back door.
5. EHOS never inspects application code: only what the application declares and sends it.
6. Asking for a permission is not having it, and an application's grant is for one environment.
7. EHOS configures the path between applications and is not on it.
8. A correlation identifier is attached from the first command, so one business process can be
   followed. Events carry it to other applications; no part assembles the whole run yet.
9. An unanswered question is never reported as a negative answer.

[The properties](architecture/cross-cutting/properties.md) says where each is enforced and tested.

## How to read maturity

Every concept carries one badge saying how real it is, and every part of a diagram the same:

| Badge | Means |
| --- | --- |
| Built | Runs today |
| Building | Under way, part of it possibly merged |
| Decided | An accepted record decides it; nothing of it is built yet |
| Planned | Described in a plan or a proposed record, not yet decided |
| Idea | Only mentioned |
| Open | A known gap |

Interim qualifies Built: what runs departs from the target, and a record says how. A page describes
the target first and, under any badge but Built, says in one line what runs today. The badges are
kept in [maturity.yml](architecture/maturity.yml), and a check fails when a page or a record
disagrees with it. In the diagrams, a planned part has a dashed outline and an open one a grey
outline, each with a tag naming its badge.

Every concept is written. The single document these pages replace is kept in git history, as it was
when it was audited ([at `04d7e78a`](https://github.com/EmpoweredHouse/eh-os/blob/04d7e78a/docs/ARCHITECTURE.md));
[#519](https://github.com/EmpoweredHouse/eh-os/issues/519) lists what in it was found wrong.

## Where the rest is

| You want | Read |
| --- | --- |
| What a word means | [glossary.md](architecture/glossary.md) |
| Why a choice was made, and what it beat | [adr/README.md](adr/README.md#the-records), every record from D-01 with its area; D-01 to D-23 are in [ADR.md](ADR.md#decisions) |
| What is still undecided, and what it blocks | [ADR.md](ADR.md#known-gaps) |
| What could turn out to be untrue | [ADR.md](ADR.md#bets) |
| The product, its users and their jobs | [VISION.md](VISION.md) |
| What must be true to deliver it | [REQUIREMENTS.md](REQUIREMENTS.md) |
| How each property and requirement is proven | [TESTING.md](TESTING.md), and [evidence/](evidence/) for what has been |
| What gets built, in what order | [ROADMAP.md](ROADMAP.md), and the plans in [plans/](plans/) |
| The fields of `ehos.yaml`, of the application manifest and of a bundle | [ehos-yaml.md](ehos-yaml.md), [manifest.md](manifest.md), [bundle.md](bundle.md) |
| The commands of `ehosctl` | [ehosctl.md](ehosctl.md) |
| How to install EHOS and deploy an application | [INSTALLING.md](INSTALLING.md) |
| How to run EHOS on this machine | [DEVELOPMENT.md](DEVELOPMENT.md) |
| How the check of the contributor agreement runs | [contributor-agreement.md](contributor-agreement.md) |
| What each version added | [CHANGELOG.md](../CHANGELOG.md) |
