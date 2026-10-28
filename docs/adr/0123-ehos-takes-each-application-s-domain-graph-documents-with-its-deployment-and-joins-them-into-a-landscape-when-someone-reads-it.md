---
status: accepted
date: 2026-10-19
decision-makers: [Emil]
consulted: [D-16, D-20, D-38, D-41, D-52, D-91, D-115, "#602", "#598", "EmpoweredHouse/eh-os-contract#297", "EmpoweredHouse/eh-os-contract#344"]
---

# D-123 · EHOS takes each application's domain graph documents with its deployment, and joins them into a landscape when someone reads it, keeping nothing joined

*Amended by [D-132](0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md) (21 October 2026):* a promotion is refused when it would stop
publishing a name another application in that environment subscribes to, read from these documents,
in the open edition. The landscape still only draws; the check reads the same documents.

*Amended on 22 October 2026 ([#701](https://github.com/EmpoweredHouse/eh-os/issues/701)):* EHOS keeps no copy of
`graph.v1.json`. It reads the schema at compile time from the `eh_os_contract_graph` it pins
(`EhOsContract.GraphRenderer.schema_path/0`), which carries it held to the engine's by a test there,
so moving the pin is all a newer format needs. A format change no longer shows as a diff in the pull
request that moves the pin; that pull request names it from the package's changelog. The
Confirmation's test of the copy goes.

*Amended by [D-134](0134-a-deployment-also-carries-its-contracts-and-process-modules-graph-documents-and-the-console-opens-an-application-s-domain-from-the-landscape-drawn-from-that-deployment.md) (22 October 2026):* a deployment
also carries its contracts' and process modules' `graph.v1` documents, at most 512 documents and
32 MiB in all, each named by its domain's document, and the console opens an application's domain
from the landscape on a page drawn from that deployment, for whoever may see its box. The landscape
still joins only the domain documents.

*Amended on 22 October 2026 ([#900](https://github.com/EmpoweredHouse/eh-os/issues/900)):* the
landscape has a box for every domain whose document an `active` deployment carried, where it had one
only for a domain that publishes or subscribes. A domain with nothing on the wire is an empty box
saying how many contracts it has, so an application that is not yet joined to another is drawn, and
the console opens its domain from it (D-134). Such domains are no longer named beside the picture;
the API's `quiet_domains` stays, always empty, since `ehosctl` 0.23.0 and earlier refuse an answer
without it; they no longer name such an application, and the next `ehosctl` lists it as drawn.

*Amended on 28 October 2026 ([#1078](https://github.com/EmpoweredHouse/eh-os/issues/1078)):* an
application whose `active` deployment carried no domain document EHOS reads has a box too, dashed
and empty, titled "no graph described", which leads to the application's page; it no longer has
only its name beside the picture on the console, where nothing said what the sentence belonged to.
The box says only that nothing describes it, not that it has no contracts. The API still names such
applications in `beside.no_documents` and `beside.unread_versions`, as `ehosctl landscape` reads
them, and its `landscape` has them as its `"application"` nodes.

*Amended by [D-137](0137-the-landscape-tells-a-reader-how-many-applications-there-it-leaves-out-for-them-and-names-none-of-them.md) (23 October 2026):* beside the picture,
the landscape says how many applications with an `active` deployment in that environment the reader
may not see, and still names none of them.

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
  documents into one **landscape**: a box per domain that publishes or subscribes, and a card per
  name a fact is published under, with an arrow from every contract that publishes it and to every
  contract that subscribes to it;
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
- **EHOS calls no route of an application.** Besides the cluster's API, the governance plane
  calls OpenBao, the log store, GitHub's keys and the mail relay (`Req` and `K8s.Client` in
  `lib/ehos/`, `Ehos.Mailer`), and an application decides each call from the credential it carries,
  none of which names EHOS itself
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

- **What EHOS reads.** Each of an application's domains' graph documents, the `graph.v1` document
  of `"kind": "domain"`: its contexts, its contracts and process modules, its actors, and the names
  it publishes facts under and subscribes to. Not a contract's or a process module's own document,
  and never an overlay (`graph_overlay.v1`): what the application's log says stays in the
  application, as its conformance report does
  ([who gets told](../architecture/evidence/who-gets-told.md)).
- **When and how it arrives.** The application's pipeline writes one document per domain, from the
  same commit as the image and the manifest (`mix eh_os_contract.graph --domain <name>`), and
  submits them with the deployment. They are optional: a deployment without them is one whose
  application has no box. A manifest version registered alone carries none, since it deploys no
  code. A promotion makes production's deployment from the candidate's, and names its documents
  and the versions it skipped; a rotation of secrets makes a deployment from the one it replaces
  ([D-99](0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)),
  and names that one's documents and skipped versions.
- **How they arrive at EHOS.** As bytes read raw, under a limit of their own, the number of
  documents a deployment may carry times the size each may have, and never through a decoder that
  has not been given those bounds; a request past that limit is answered as one past the manifest's
  is today, 413 and unrecorded (`EhosWeb.Plugs.RawBody`).
- **How EHOS reads them.** Decoded as JSON by a decoder given its bounds before it reads anything,
  as `.claude/review.md` asks of decoded data: each one's size, its depth, the length of each of its
  lists and the number of keys of each of its objects, with at most as many reasons kept as for a
  manifest ([D-38](0038-manifest-schema-and-digest.md)); one that is not JSON or is past a bound
  fails there. Then, in this order: it must hold no NUL (as a manifest may not,
  [D-49](0049-unstorable-text-is-refused-where-a-request-enters.md)), and have a `schema` of the
  form `eh_os_contract.graph.v<n>`, where `<n>` is a whole number from 1 to 9999 written in ASCII
  digits with no leading zero; a document of version 1 must also be of `"kind": "domain"`, and a
  deployment carries at most one of version 1 for each domain. A document that fails any of these is
  refused with its reasons, and the deployment with it: neither the documents nor the deployment is
  kept, and the refusal is recorded as a refused deployment is. `releases.md` names the interface
  `eh_os_contract.graph/v1` ([interfaces](../releases.md#interfaces)).
- **Another version of the format.** A document that passes those checks and names a version other
  than 1, as a future `graph.v2` will, is skipped, not refused: EHOS keeps none of it but the number
  of its version, once for each number, and the deployment goes on. A skipped document counts
  towards the number a deployment may carry, as any other does. EHOS does not read a skipped
  document, so it does not know its domain, and the rule of one document for each domain covers only
  version 1: a deployment may carry a domain's document of version 1 and one of version 2, as a
  pipeline might while it moves between them. What EHOS reads is drawn, and beside the picture the
  console says which versions it did not read, not that a domain is missing. A newer version does
  not stop a deployment because a picture is not a reason to, and an application that moves to a
  newer eh-os-contract would otherwise not deploy to an EHOS released before it. A document that is
  malformed or past a bound, or one of version 1 drawn under another application's name, still stops
  one: it is a fault of the pipeline or an attempt to draw another's publication, seen at the first
  deployment that carries it. What is skipped is not kept to be read later, and a promotion or a
  rotation of secrets carries what was kept without submitting documents again, so what EHOS skipped
  is drawn only once the pipeline submits a new deployment to an EHOS that reads that version.
- **Who may publish what.** A document is refused, with the deployment, when a domain other than
  the one named as the application publishes, or a name it publishes under does not begin with the
  application's name followed by a dot, the separator of a name's parts: the rule eh-os-contract
  holds an application to when its contracts compile (the name's first part is its domain's) and
  when it starts (`EhOsContract.Auth`, only the domain named as the application publishes), which
  EHOS holds the document to as it arrives. The dot matters, since one application's name can begin another's (`my` and
  `my-shop`): without it, `my` could publish under `my-shop.order_placed.v1`. So a document cannot
  draw its application as the publisher of another's name.
- **What EHOS keeps of them.** What `graph.v1` holds as EHOS knows it, and nothing else. EHOS keeps a
  copy of eh-os-contract's schema, `graph.v1.json`, held to the package's by a test, as it holds
  `ehos_design`'s tokens ([D-122](0122-ehos-s-mail-is-written-in-heex-inlined-by-premailex-styled-from-ehos-design-s-tokens-and-sent-with-a-plain-text-part.md)).
  At every level, a key the copy does not have is dropped, and a node or a relation of a kind, or
  with a value, it does not know is dropped with it, not refused, since `graph.v1` is
  eh-os-contract's and changes only by addition (`graph-renderer.md`, the amendment of 15 October):
  a newer engine's document is still taken. What remains is validated against the copy, and a
  document that fails is refused. So nothing an application adds beyond the format, and no known
  key of the wrong type, reaches the console or the API; of a document EHOS skips, only the number
  of its version does, a number EHOS parsed itself.
- **Where they are kept.** Once per application, by a digest EHOS computes over the canonical form
  of what it keeps, as it computes a manifest's (D-38), never the document's own `digest`; never
  changed; each deployment names the documents it carried. So the history of an environment says
  what each deployment declared, and a document deployed many times is kept once.
- **Where the landscape is kept.** Nowhere. When someone reads an environment's landscape, EHOS
  takes the documents of each application's latest `active` deployment there and joins them with
  `Landscape.join/1`. A deployment stays `active` until a later one becomes active
  ([D-65](0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md),
  [D-67](0067-a-deployment-fails-and-its-object-is-left-alone-by-the-operator-s-stall-marker.md)),
  so while later ones are `pending` or `activating`, and after one fails, the landscape draws the
  earlier one, never one being rolled out or one that failed. So it is not always the deployment
  the application's page calls in force, which may be a later one still being rolled out.
  `active` says the deployment's workload became available, not that it runs now: after a stall
  the operator puts the last available workload back, or scales the workload to zero where it
  cannot ([#108](https://github.com/EmpoweredHouse/eh-os/issues/108)), and the box is drawn
  either way. An application with no `active` deployment there has no box. Joining is a function
  of documents EHOS already holds, so a kept copy could only fall behind them.
- **Who sees what.** An application's boxes are joined only for a reader who may open that
  application's page in that environment, which today is a holder of `ehos.application.register`
  or `ehos.application.deploy` there (`EhosWeb.Authorize`, as
  `Ehos.Deployments.visible_environments/2` applies it to one application).
  The landscape draws no box and no contract of an application the reader may not see. A name a
  visible application subscribes to is drawn as that application declares it, as coming from
  outside the set when its publisher is hidden. Since a name EHOS keeps begins with its
  publisher's name and a dot, the reader learns which application publishes it, as the subscribing
  application's own document already says; the landscape names no other application they may not
  see. Which applications a reader may see in an environment is read once per landscape, from the
  scopes they hold and the rule `visible_environments/2` applies with them, that an ephemeral
  environment holds nothing of an application but its own
  ([D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md),
  [#647](https://github.com/EmpoweredHouse/eh-os/issues/647)), and not by asking for each
  application which environments it is visible in.
- **What the picture leaves out, said beside it.** A domain that neither publishes nor subscribes
  has no box, and neither has an application with no `active` deployment there. Beside the
  picture, the console names the applications the reader may see that have no `active` deployment
  there, those whose `active` deployment sent no documents, those whose `active` deployment sent
  documents of a version EHOS did not read when they were submitted, with the version and that
  they are drawn once the pipeline submits a new deployment to an EHOS that reads it, and the
  domains with nothing published or subscribed, so none is mistaken for another.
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

*Not taken for now:* keeping the joined graph. Joining is a function of documents kept by digest,
so a join remembered by the digests it was made from could not fall behind them, and it is the
remedy when reads grow slow. Until then it is one more thing to build: a read costs one
deployment's documents for each application the reader may see, which grows with the number of
applications and is bounded by nothing else.

### Consequences

- Good, because the picture of an environment is what was deployed there, kept for every
  deployment, and is shown while an application is down, once a deployment of it has been
  `active` there.
- Good, because the governance plane calls no application, holds no credential for one, and a
  workload offers EHOS nothing new to reach.
- Good, because an application made from the template is covered by its pipeline, without
  mounting eh-os-contract's web package or deciding who may read its JSON API.
- Good, because the console and an application's dashboard draw with one component, so the two
  pictures of a domain never differ.
- Good, because an application on a newer eh-os-contract deploys to an older EHOS: a document of a
  version EHOS does not read is skipped, not a reason to refuse the deployment.
- Bad, because what EHOS skipped of such an application is not drawn until its pipeline submits a
  new deployment to an EHOS that reads that version; a promotion or a rotation does not bring it
  back. Mitigation: the console names, beside the picture, the applications whose documents it did
  not read, with their version.
- Bad, because what a newer `graph.v1` adds is dropped until EHOS's copy of the schema and its
  `eh_os_contract_graph` are raised, in a release of EHOS, and stays dropped from a deployment
  already taken, and from a promotion or a rotation made from one, since EHOS keeps only what it
  knew. Mitigation: none in EHOS; a deployment the pipeline submits after the release draws it.
- Bad, because the pipeline has work to do: the application template's workflow and `ehosctl`'s
  deployment write and send the documents, in ehos-tools. Until an application has an `active`
  deployment from a pipeline that does, it has no box. Mitigation: the console names, beside the
  picture, the applications the reader may see that have no `active` deployment there, and those
  whose `active` deployment sent no documents.
- Bad, because `POST /api/v1/deployments` takes the manifest's own bytes as its body today, so
  carrying documents changes the route's shape or adds a route: a change to `ehos.api` that
  `ehosctl` follows, and that raises the oldest `ehosctl` EHOS serves in full if the old shape goes
  ([releases.md](../releases.md#what-an-installation-says-about-itself-get-apiv1)).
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
  every label through HEEx, which escapes it, under `default-src 'self'`; a document is bounded
  before it is read, and keeps only the keys of the format.
- Bad, because every read of a landscape decodes and joins the documents of every application the
  reader may see, a cost that grows with their number. Mitigation: each document is bounded, and a
  join remembered by its documents' digests is ready to add when reads grow slow.
- Bad, because a label or a source in a document is free text in the client's language and may
  name a person, such as someone interviewed for the material. EHOS keeps a document for as long as
  the application's manifest versions, which is for good, and shows it to whoever may open the
  application. Mitigation: none in EHOS; a contract that names a person names them in the
  application's code too, and erasing it is a change of the contract and a new deployment, with
  the old document still kept. A document names more than a manifest does: every node carries
  `source`, where it comes from in the material, the field most likely to name someone. Keeping only
  the part of a document the landscape draws would keep less; it is not taken, because a panel
  shows a contract's facts from the domain's whole document, and EHOS would then write its own
  extract of eh-os-contract's format. This record accepts what is left.
- Neutral: the landscape is not the dependency graph [D-16](../ADR.md#d-16) and
  [G-16](../ADR.md#g-16) need. It holds the names each side declares, not which fields a
  reader uses, and it decides nothing.
- Neutral: [D-41](0041-integration-events-publish-consumes-and-inbox.md), proposed, would carry
  publications and subscriptions in the manifest so that EHOS grants them. Both would come from the
  same contracts of the same commit; the grants would decide delivery, and the landscape would
  still only draw.

### Confirmation

None of these exists yet; each is written with the code that builds this decision:

- a deployment submitted with domain documents keeps them once per digest EHOS computes, without a
  key, kind or value its copy of the schema does not have; one carrying a document past a bound, not
  JSON, holding a NUL, with a `schema` not of the format's form (`v0`, `v01`, `v1.0`, `V2`, a number
  past 9999), of version 1 and not a domain's, a second of version 1 for one domain, failing the
  copy, or publishing under a name that does not begin with its application's and a dot (`my`
  under `my-shop.…`) is refused with its reasons, keeps neither, and is recorded as refused; a
  request past the documents' own limit is answered 413;
- a deployment carrying a document of `eh_os_contract.graph.v2` is kept without it and names the
  number 2, once however many it carried; one whose `v2` document holds a NUL is refused, and one
  whose documents of both versions together pass the limit on their number is refused; its
  application is named beside the picture with that version, and a promotion or a rotation made
  from it names the number too, also when it is made after EHOS is raised to one that reads `v2`;
- a deployment carrying a domain's document of version 1 and one of version 2 draws that domain
  from the first and names version 2 beside the picture;
- a test fails when EHOS's copy of `graph.v1.json` differs from the one `eh_os_contract_graph`'s
  version is built against;
- the worst document the bounds let through is timed, its reasons included;
- a landscape read for an environment joins, for each application the reader may open there and no
  other, so none in another application's ephemeral environment, even for a reader whose binding
  covers the whole application, the documents of its latest `active` deployment there and of no
  other deployment: with a later one `pending`, `activating` or `failed`, the earlier one's; with
  none `active`, no box, and the application named beside the picture as one with no `active`
  deployment there, not as one whose deployment sent no documents; once a rotation of secrets is
  `active`, the documents of the deployment it was made from;
- neither the picture nor what is said beside it names any other application, except as the
  beginning of a name a visible one subscribes to;
- the console's landscape page sets no `style` attribute and raises no violation under
  `default-src 'self'`, as the package's own test holds for its canvas;
- the API's route for it is in [docs/ehosctl.md](../ehosctl.md), which
  `test/ehos_web/ehosctl_routes_test.exs` holds to the router.

## Pros and cons of the options

### Submitted with the deployment

- Good, because it is D-16's rule, applied to a picture: what EHOS knows of an application comes
  with the package it deploys.
- Good, because it needs no route of a running application and no credential to call one.
- Good, because promotion and history already follow a deployment, and the documents follow
  with it.
- Bad, because the pipeline has one more thing to write and send, and an application already
  deployed shows nothing until a deployment of it from such a pipeline becomes `active`.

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
([#598](https://github.com/EmpoweredHouse/eh-os/issues/598)). Emil accepted it on 19 October 2026,
after deciding that a document of another version of the format is skipped rather than refused.

eh-os-contract's side: `graph-renderer.md`'s amendments of 15 October 2026 and their discussion,
[EmpoweredHouse/eh-os-contract#297](https://github.com/EmpoweredHouse/eh-os-contract/issues/297);
the joining function,
[`landscape.ex`](https://github.com/EmpoweredHouse/eh-os-contract/blob/main/packages/eh_os_contract_graph/lib/eh_os_contract/graph_renderer/landscape.ex);
the schema, `packages/eh_os_contract/priv/schema/graph.v1.json` there.

Revisit if D-16's build stage boots each candidate: its served documents could then be compared
with those submitted, as its specifications would be. Revisit too if an installation holds so many
applications that joining on every read is slow, which would make a kept landscape worth its
staleness.
