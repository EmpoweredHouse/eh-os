# The landscape of applications

<!-- generated: concept landscape -->

**Maturity:** [Built](../../evidence/stage-16.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-41](../../adr/0041-integration-events-publish-consumes-and-inbox.md), [D-123](../../adr/0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md), [D-132](../../adr/0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md), [D-134](../../adr/0134-a-deployment-also-carries-its-contracts-and-process-modules-graph-documents-and-the-console-opens-an-application-s-domain-from-the-landscape-drawn-from-that-deployment.md), [D-137](../../adr/0137-the-landscape-tells-a-reader-how-many-applications-there-it-leaves-out-for-them-and-names-none-of-them.md)

<!-- /generated -->

A company's applications form one system only where one publishes an event another subscribes to,
and nobody sees that system whole from inside any one of them. The **landscape** is the picture of
it for one environment: a box for each domain there, holding its contracts that publish or
subscribe, and between the boxes, each name an event is published under, with an arrow from every
contract that publishes it and to every contract that subscribes to it.

EHOS takes each domain's graph document with the application's deployment, joins them when
someone reads the landscape, and keeps nothing joined
([D-123](../../adr/0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md)).

What runs today: EHOS carries the package that draws the documents, and reads their format's
schema from it, so it checks documents against the format the package draws, and draws the package's example
documents on a page that exists in development only. A deployment decided with documents reads,
refuses or keeps them as the design below says, and a promotion and a rotation carry them; its
database role may add a kept document and what a deployment carried, never change or delete them
([the migration](../../../priv/repo/migrations/20261020150000_create_graph_documents.exs),
[the test](../../../test/ehos/repo/runtime_role_test.exs)), though the database's owner, who runs
the migrations, still may. EHOS's API takes the documents beside the manifest of a deployment, and the API
and the console's page answer and draw an environment's landscape joined from them for what the
reader may see ([Stage 16](../../plans/stage-16-the-landscape-of-applications.md)). The
application template's pipeline writes the documents into the bundle of each build it registers,
and a deployment that names a build carries them ([builds](../operation/builds.md)). ehos_contract
writes the graph documents and draws them, one application at a time, in the dashboard an
application may mount.

A deployment also takes its contracts' and process modules' documents, each checked against its
domain's and kept as a domain's is, while the landscape still joins the domains' alone
([#884](https://github.com/EmpoweredHouse/eh-os/issues/884)). A box's domain, and a contract in
it, opens on a page of the deployment it is drawn from, where the explorer draws them, and the API
lists and answers them for `ehosctl`
([#890](https://github.com/EmpoweredHouse/eh-os/issues/890)), and the application template's
pipeline writes every document, which `ehosctl graph` reads
([the plan](../../plans/inside-an-application.md)).

## The design

- **What an application gives.** One graph document per domain, written by ehos_contract from the
  contracts: its contexts, contracts, process modules and actors, and the names it publishes events
  under and subscribes to. Never what its log says about them, which stays in the application with
  its [conformance](../evidence/conformance.md).
- **When it arrives.** The application's pipeline writes the documents from the commit it builds,
  into the bundle it registers as a [build](../operation/builds.md), beside the image and the
  [application manifest](../agreement/application-manifest.md). A deployment that names the build
  carries them; one made from an image and a manifest carries the documents submitted with it, or
  none. EHOS keeps each once, as it keeps a
  manifest version, and each deployment names the ones it carried, so a promotion carries them to
  production, a rotation of secrets to the deployment it makes, and an environment's history says
  what each deployment declared. EHOS asks no running application for them.
- **How EHOS reads them.** Read raw, and bounded before anything reads them, in number, size, depth,
  the length of every list and the keys of every object; refused with its reasons, with the
  deployment that carries it or the build that registers it, when a document is past a bound, not
  JSON, holds a NUL, has no `schema` of the format's form, or, of version 1, is not a domain's, is a second for one domain, fails the format's
  schema, or is published by a domain other than the application's or under a name that is
  not its application's. A well-formed document of another version of the format, such as a future
  `graph.v2`, is skipped and the deployment goes on, so a newer ehos_contract does not stop one by
  its version alone. A build keeps only the documents EHOS read when it was registered, so what was
  skipped is drawn once a build registered with, or a deployment submitted to, an EHOS that reads
  that version is deployed; a promotion or a rotation does not bring it. EHOS keeps only what the format holds
  as EHOS knows it, dropping what it does not know without refusing it, since the format belongs to
  ehos_contract and grows only by addition, and keeps each document once, by a digest it computes
  itself.
- **The landscape is joined when it is read.** EHOS takes the documents of each application's
  latest `active` deployment in the environment, which stays the one drawn while a later one is
  rolled out and after one fails, and joins them by the names events are published under, with the
  function ehos_contract provides for it. Nothing joined is kept, so it cannot fall behind
  what was deployed.
- **Who sees what.** A reader sees the boxes of the applications whose page they may open in that
  environment, and no contract of any other. A name a visible application subscribes to is drawn
  as that application declares it, as coming from outside when its publisher is hidden; since EHOS
  keeps no name that does not begin with its publisher's name and a dot, the reader learns which
  application publishes it, as the subscribing application's own document already says. Of the
  other applications running there the reader learns only how many there are
  ([D-137](../../adr/0137-the-landscape-tells-a-reader-how-many-applications-there-it-leaves-out-for-them-and-names-none-of-them.md)).
  The landscape also says what is in force there, from the versions in force: for each publisher
  the reader may open, whether each of its names is in force or only declared by its documents,
  the fields of one in force, its readers the reader may open, each granted or only declared, also
  one whose deployments carry no documents, and how many applications the reader may not open are
  granted it, none of them named. Of a publisher the reader may not open it says nothing of the
  kind ([D-41](../../adr/0041-integration-events-publish-consumes-and-inbox.md),
  [`Ehos.Deployments.LandscapeDrawing`](../../../lib/ehos/deployments/landscape_drawing.ex)).
  The console and the API give it as a list beside the picture; the arrows on the picture carry
  no mark of their state yet
  ([EmpoweredHouse/ehos_contract#708](https://github.com/EmpoweredHouse/ehos_contract/issues/708)).
- **What it leaves out, said beside it.** A domain with nothing published or subscribed has a box
  all the same, empty and saying how many contracts it has, so an application that sent its
  domain's document is drawn and its domain can be opened from it
  ([#900](https://github.com/EmpoweredHouse/eh-os/issues/900)). An application whose `active`
  deployment sent no domain document EHOS reads has a box of its own, dashed and empty, "no graph
  described", that leads to its page: nothing says what it publishes or subscribes to, which is not
  to say it has no contracts ([#1078](https://github.com/EmpoweredHouse/eh-os/issues/1078)). An
  application with no `active` deployment there has no box. Beside the picture, the console names
  the applications the reader may see that have no `active` deployment there, and those whose
  `active` deployment carries documents of a version EHOS did not read when they were submitted,
  with the version, so none is mistaken for another; the API also names those whose deployment
  sent no documents, as `beside.no_documents`. It also says how
  many applications with an `active` deployment there the reader may not see, naming none, so a
  picture of a part is not taken for the whole, and points to the reader's roles; the API answers
  it as `beside.hidden_applications`, and `ehosctl landscape` shows it.
- **Going down into an application.** A deployment also carries its contracts' and process
  modules' graph documents, each named by its domain's, read, refused and kept as a domain's is,
  at most 512 documents and 32 MiB in all. From a box, the console opens the application's domain
  on a page drawn from the deployment the landscape drew: its contracts, a contract's commands,
  events, read models and queries, a unit's lifecycle, a process module's stages, with the
  explorer the application's dashboard uses and none of the log's numbers. Whoever may see the box
  sees what is in it, and the landscape itself still joins only the domains' documents
  ([D-134](../../adr/0134-a-deployment-also-carries-its-contracts-and-process-modules-graph-documents-and-the-console-opens-an-application-s-domain-from-the-landscape-drawn-from-that-deployment.md)).
  Built ([#878](https://github.com/EmpoweredHouse/eh-os/issues/878)).
- **Where it is drawn.** In the console, on a page of its own where the reader chooses the
  environment, which the page of an environment opens at that application's box
  ([#1079](https://github.com/EmpoweredHouse/eh-os/issues/1079)), by the same component that
  draws a domain in an application's own dashboard, so the two pictures never differ; and as a
  document through EHOS's API, for `ehosctl`.
- **Which edition.** The landscape shows what applications declare and reasons about none of it, so
  it is the registry's, in the open edition ([D-20](../../ADR.md#d-20)).

## What it will not show or protect against

- **That a declaration is true.** The documents say what the pipeline says. EHOS cannot check that
  they describe the image deployed beside them, as it cannot for the manifest, so an application
  can draw a publication it does not make. Nothing is granted, delivered or refused from the
  landscape.
- **What a change breaks.** The landscape holds the names each side declares, not the fields a
  reader uses, so it is not the graph that [dependencies and collisions](dependencies-and-collisions.md)
  need. A promotion's check of its readers reads the same documents, not the landscape, which
  still only draws ([D-132](../../adr/0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md)).
- **Whether an event crosses.** It draws a subscribed event whether or not it is granted or delivered;
  delivery is [how an event crosses a boundary](event-delivery.md).
- **A person's name, once written.** A label in a graph document is free text in the client's
  language and may name a person, its `source` most of all. EHOS keeps every document, as far as
  the format holds it, as long as the application's manifest versions, which is for good, and
  erases nothing from them.
- **A fast read whatever the number of applications.** Each read joins one deployment's documents
  for every application the reader may see, so its cost grows with their number; a join remembered
  by the documents' digests is the remedy D-123 leaves for when reads grow slow.

## Where the detail is

The document and the drawing: ehos_contract's
[`graph-renderer.md`](https://github.com/EmpoweredHouse/ehos_contract/blob/main/docs/adr/graph-renderer.md),
and its joining function,
[`landscape.ex`](https://github.com/EmpoweredHouse/ehos_contract/blob/main/packages/ehos_contract_graph/lib/ehos_contract/graph_renderer/landscape.ex).
The interface's name and version: [releases.md](../../releases.md#interfaces). The design:
[D-123](../../adr/0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md).

Part of [The system of applications](../system.md).
