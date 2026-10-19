---
status: proposed
date: 2026-10-19
decision-makers: []
consulted: [D-16, D-20, D-38, D-41, D-52, D-91, D-115, "#602", "#598", "EmpoweredHouse/eh-os-contract#297", "EmpoweredHouse/eh-os-contract#344"]
---

# D-123 · EHOS takes each application's domain graph documents with its deployment, and joins them into a landscape when someone reads it, keeping nothing joined

## Context and problem statement

eh-os-contract decided, in two amendments of 15 October 2026 to its
[`docs/adr/graph-renderer.md`](https://github.com/EmpoweredHouse/eh-os-contract/blob/main/docs/adr/graph-renderer.md),
that EHOS's console draws applications' contracts:

- the engine writes each contract, process module and domain as a `graph.v1` document, a graph of
  facts with nothing of how it is drawn (`mix eh_os_contract.graph`, and `GET /graph/…` of the
  JSON API an application may mount);
- the package `eh_os_contract_graph` draws one, in HEEx cards laid out by dagre, and is the same
  component in an application's dashboard and in the console;
- its function `EhOsContract.GraphRenderer.Landscape.join/1` joins several applications' domain
  documents into one **landscape**, a box per domain and a card per name a fact is published under,
  with an arrow from every contract that publishes it and to every contract that subscribes to it;
- "the Console fetches the documents and owns the screen", reading them "from each application's
  JSON API".

eh-os said nothing of it, which [#602](https://github.com/EmpoweredHouse/eh-os/issues/602) found
while the architecture was compared with eh-os-contract's decision files
([#598](https://github.com/EmpoweredHouse/eh-os/issues/598)). On 17 October 2026 the user decided
that EHOS takes it on. What eh-os-contract left to EHOS is how: what EHOS reads from an application,
when and through what it arrives, and where the joined graph is kept.

Three things in eh-os bear on it:

- **What EHOS reads from a contract is the application manifest alone**
  ([what is generated](../architecture/agreement/generated-outputs.md#what-ehos-reads)), and
  [D-16](../ADR.md#d-16) says the versioned specification comes from the deployment package, while
  a running instance's endpoint only verifies it.
- **The application template does not mount the JSON API**, so an application made from it serves
  no `graph.v1` document
  ([what is generated](../architecture/agreement/generated-outputs.md#where-what-runs-falls-short)).
- **EHOS calls no route of an application.** The governance plane's own calls go to OpenBao, the
  log store and GitHub's keys (`Req` in `lib/ehos/`), and an application decides each call from the
  credential it carries, none of which names EHOS itself
  ([reachability](../architecture/application/reachability.md)). A compromised governance plane
  reaches every application by what it deploys
  ([D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)),
  but nothing EHOS does today asks an application for anything.

## Decision drivers

1. One picture for one environment, drawn from what each application of that environment
   declares, by the same component the application's own dashboard uses.
2. What EHOS shows of an application is tied to what it deployed, as the manifest is: the commit
   whose image runs, not whatever answers at an address.
3. No new path from the governance plane into a workload, and no credential that would let EHOS
   call an application as itself.
4. The application template's applications are covered without mounting anything more.
5. One truth: nothing kept twice that can disagree.

## Considered options

1. **Submitted with the deployment.** The pipeline writes each domain's `graph.v1` document from
   the commit it builds, and sends them with the image and the manifest. EHOS keeps them with that
   deployment.
2. **Fetched from the running application.** EHOS calls `GET <mount>/graph/domain/<name>` on each
   application in each environment, as eh-os-contract's amendment describes.
3. **Carried inside the application manifest.** The manifest gains a key that holds the domain
   documents.

Where the joined graph lives was a second question, with two answers: kept, and refreshed when a
deployment changes; or joined each time someone reads it.

## Decision outcome

Chosen option: **"Submitted with the deployment"**, with the landscape **joined when it is read and
kept nowhere**, because it ties the picture to what was deployed as D-16 ties the specification,
needs nothing of a running workload, and leaves one copy of each fact.

- **What EHOS reads.** Each of an application's domain documents, the `graph.v1` document of
  `"kind": "domain"`: its contexts, its contracts and process modules, its actors, and what it
  publishes and subscribes to by the name on the wire. Not a contract's or a process module's own
  document, and never an overlay (`graph_overlay.v1`): what the application's log says stays in the
  application, as its conformance report does
  ([who gets told](../architecture/evidence/who-gets-told.md)).
- **When and how it arrives.** The application's pipeline writes one document per domain, from the
  same commit as the image and the manifest (`mix eh_os_contract.graph --domain <name>`), and
  submits them with the deployment. They are optional: a deployment without them is a deployment
  whose application has no box. A manifest version registered alone carries none, since it
  deploys no code. A promotion makes production's deployment from the candidate's, and its
  documents with it.
- **How EHOS reads them.** Bounded as the manifest is ([D-38](0038-manifest-schema-and-digest.md)):
  a document too large, not JSON, or not a domain document is refused with its reasons, and the
  deployment with it, before anything is stored. A key EHOS does not know is kept and ignored, not
  refused, because `graph.v1` is eh-os-contract's and changes only by addition (`graph-renderer.md`,
  the amendment of 15 October). The documents carry no version of their own; EHOS takes them as
  `eh_os_contract.graph/v1`, which [releases.md](../releases.md#interfaces) lists.
- **Where they are kept.** With the deployment, never changed, so the history of an environment
  says what each deployment declared.
- **Where the landscape is kept.** Nowhere. When someone reads an environment's landscape, EHOS
  takes the documents of each application's current deployment there and joins them with
  `Landscape.join/1`. Joining is a function of documents EHOS already holds, so a kept copy could
  only fall behind them.
- **Who sees what.** An application's boxes are joined only for a reader who may open that
  application's page in that environment, which today is a holder of `ehos.application.register`
  or `ehos.application.deploy` there (`EhosWeb.Authorize`, `Ehos.Deployments.visible_environments/2`).
  A name subscribed to whose publisher the reader may not see is drawn as coming from outside the
  set, which the function already does, so the landscape names no application the reader may not
  see.
- **How it is drawn.** The console's page draws it with `eh_os_contract_graph`'s canvas. EHOS
  depends on that package by a released version, as it depends on `ehos_design`, and serves its
  script under its own content security policy, which the package is built for
  (`default-src 'self'`, no `style` attribute, positions through the CSSOM).
- **`ehosctl`.** A route of `/api/v1` returns an environment's landscape as the document the console
  draws, under the same rule of who sees what, and `ehosctl` gets a command for it, with its row in
  [docs/ehosctl.md](../ehosctl.md), in the change that builds it.
- **The editions.** The landscape is the registry's: it shows what each application declares and
  reasons about none of it, so it is in the open edition ([D-20](../ADR.md#d-20)). Checking a
  change against it, a reader left behind or a publication gone, is the reasoning across
  applications that D-20 puts in the edition for an organization, and this record decides none of
  it.

*Rejected for the landscape:* keeping the joined graph and refreshing it on each deployment, which
is a cache of a pure function with one more way to be wrong, and nothing to gain while an
installation holds tens of applications, not thousands.

### Consequences

- Good, because the picture of an environment is what was deployed there, kept for every
  deployment, and is shown while an application is down or not yet started.
- Good, because the governance plane calls no application, holds no credential for one, and a
  workload offers EHOS nothing new to reach.
- Good, because an application made from the template is covered by its pipeline, without
  mounting eh-os-contract's web package or deciding who may read its JSON API.
- Good, because the console and an application's dashboard draw with one component, so the two
  pictures of a domain never differ.
- Bad, because the pipeline has work to do: the application template's workflow and `ehosctl`'s
  deployment write and send the documents, in ehos-tools. Until an application is deployed again
  by a pipeline that does, it has no box. Mitigation: the landscape lists the applications of the
  environment that have no documents, so a missing box is never mistaken for an application with
  nothing on the wire.
- Bad, because eh-os-contract's amendment says the console reads the documents from each
  application's JSON API; it needs a dated correction pointing here
  ([EmpoweredHouse/eh-os-contract#344](https://github.com/EmpoweredHouse/eh-os-contract/issues/344)).
- Bad, because EHOS takes one more dependency with a JavaScript bundle (dagre, MIT; d3-zoom and its
  modules, ISC and BSD-3-Clause), whose notices travel with EHOS's image, and whose fixes reach an
  installation only through a release of EHOS.
- Bad, because the documents say what the pipeline says. EHOS cannot check that they describe the
  image beside them, as it cannot for the manifest
  ([the application manifest](../architecture/agreement/application-manifest.md#what-ehos-cannot-check)),
  and an application, or whoever controls its pipeline, can draw a publication it does not make.
  Mitigation: the landscape is shown as what applications declare, and nothing is granted,
  delivered or refused from it.
- Bad, because the console draws text another application wrote. Mitigation: the package renders
  every label through HEEx, which escapes it, under `default-src 'self'`, and a document's size is
  bounded before it is stored.
- Neutral: the landscape is not the dependency graph [D-16](../ADR.md#d-16) and
  [G-16](../ADR.md#g-16) need. It holds the names on the wire each side declares, not which fields a
  reader uses, and it decides nothing.
- Neutral: [D-41](0041-integration-events-publish-consumes-and-inbox.md), proposed, would carry
  publications and subscriptions in the manifest so that EHOS grants them. Both would come from the
  same contracts of the same commit; the grants would decide delivery, and the landscape would
  still only draw.

### Confirmation

None of these exists yet; each is written with the code that builds this decision:

- a deployment submitted with domain documents keeps them, and one whose document is too large, not
  JSON or not a domain document is refused with its reasons and stores nothing;
- a landscape read for an environment joins the current deployment's documents of each application
  the reader may open there, and no other;
- the console's landscape page sets no `style` attribute and raises no violation under
  `default-src 'self'`, as the package's own test holds for its canvas;
- the API's route for it is in [docs/ehosctl.md](../ehosctl.md), which
  `test/ehos_web/ehosctl_routes_test.exs` holds to the router.

## Pros and cons of the options

### Submitted with the deployment

- Good, because it is D-16's rule, applied to a picture: what EHOS knows of an application comes
  with the package it deploys.
- Good, because it needs no route of a running application and no credential to call one.
- Good, because promotion, history and teardown already follow a deployment, and the documents
  follow with it.
- Bad, because the pipeline has one more thing to write and send, and an application already
  deployed shows nothing until it is deployed again.

### Fetched from the running application

- Good, because it needs nothing of the pipeline, and an application that mounts the JSON API is
  read as it is.
- Bad, because the template's applications do not mount it, and one that does decides who may read
  it through its own resolver: EHOS would need a credential that names EHOS, a principal no
  application accepts today, which every application would have to grant, and keep granting, for a
  picture.
- Bad, because the governance plane would reach into every workload of every environment over the
  network, which it does not do for anything today, and would wait on each.
- Bad, because the picture is whatever answers at the moment, nothing while the application is
  down, and nothing kept of what it was.
- Bad, because it goes against D-16: a running instance's endpoint verifies a specification, it is
  not where EHOS learns it.

### Carried inside the application manifest

- Good, because it arrives through the route that already exists, with no second document.
- Bad, because the manifest is EHOS's interface, read strictly, and `graph.v1` is eh-os-contract's,
  read by addition: one document would follow two rules.
- Bad, because a label or a description changed in a contract would change the manifest's digest,
  the name of its version, while nothing it grants changed.

## More information

Decided under [#602](https://github.com/EmpoweredHouse/eh-os/issues/602), found during the
architecture's comparison with eh-os-contract
([#598](https://github.com/EmpoweredHouse/eh-os/issues/598)).

eh-os-contract's side: `graph-renderer.md`'s amendments of 15 October 2026 and their discussion,
[EmpoweredHouse/eh-os-contract#297](https://github.com/EmpoweredHouse/eh-os-contract/issues/297);
the joining function,
[`landscape.ex`](https://github.com/EmpoweredHouse/eh-os-contract/blob/main/packages/eh_os_contract_graph/lib/eh_os_contract/graph_renderer/landscape.ex);
the schema, `packages/eh_os_contract/priv/schema/graph.v1.json` there.

Revisit if D-16's build stage boots each candidate: its served documents could then be compared
with those submitted, as its specifications would be. Revisit too if an installation holds so many
applications that joining on every read is slow, which would make a kept landscape worth its
staleness.
