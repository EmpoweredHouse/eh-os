---
status: accepted
date: 2026-10-22
decision-makers: [Emil]
consulted: [D-16, D-20, D-38, D-123, D-132, "#878", "#779", "#793", "#875"]
---

# D-134 · A deployment also carries its contracts' and process modules' graph documents, and the console opens an application's domain from the landscape, drawn from that deployment

## Context and problem statement

[D-123](0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md)
has EHOS take each application's domain `graph.v1` documents with its deployment and join them,
when someone reads it, into one landscape of an environment: a box per domain that publishes or
subscribes, holding only the contracts that do, and a card per name a fact is published under. It
takes "not a contract's or a process module's own document", so what happens inside an application
is not in EHOS at all: the commands a person gives, the events they cause, the queries the
application answers, its rules, its read models, the stages of its processes. Only the
application's own dashboard draws them, from the engine in the application.

On 22 October 2026, checking the landscape by hand on the local cluster, the user asked why
commands, events and queries are not shown
([#878](https://github.com/EmpoweredHouse/eh-os/issues/878)). An installation's administrator does
not run each application and should not have to open every one to learn how it works; they study
the applications from the console, going from a box down into its contracts and their units.

`eh_os_contract_graph` already draws every finer picture: a domain's `:system` and `:context_map`,
a contract's `:contract`, `{:unit, id}` and `{:lifecycle, id}`, a process module's `:process`. Its
`EhOsContract.GraphRenderer.Explorer` moves between them and gets each document from a
`EhOsContract.GraphRenderer.Loader` the host implements, by a reference `{:domain, module}`,
`{:contract, id}` or `{:process, id}`, with an overlay of the log that may be `nil`. What is
missing is in EHOS (the documents, the page, the route) and two small things in the package: the
landscape's panel opens nothing (`Places.destination/3` knows no landscape), and the explorer always
starts at the domain.

## Decision drivers

1. What the console shows of an application is what its deployment declared (D-123's driver 2,
   [D-16](../ADR.md#d-16)): the same commit as the image, never whatever answers at an address.
2. No new path from the governance plane into a workload, and no credential to call one (D-123's
   driver 3).
3. The application's dashboard and the console draw one component, so the two pictures never
   differ.
4. Whoever may already see an application's box can learn how it works without a role made for
   it, and nobody else learns anything.
5. Bounds that a real application fits with room, and that leave the governance plane's exposure
   to a pipeline stated and limited.

## Considered options

How the documents reach EHOS:

1. **Carried by the deployment, beside the domain documents.** The pipeline writes every
   contract's and process module's document from the commit it builds
   (`mix eh_os_contract.graph`), and submits them as further `graph` parts of the deployment's
   body, read and kept as a domain's are.
2. **Submitted on a route of their own after the deployment**, naming it.
3. **Fetched from the running application's JSON API** (`GET <mount>/graph/<contract>`), as
   eh-os-contract's `Loader` describes for a host with no engine.

Who may see an application's inner picture:

1. **Whoever may see its box**: a reader who may open the application's page in that environment,
   as D-123 says.
2. **A narrower reader**, through a scope of its own (say `ehos.application.inspect`), since
   commands, queries and rules say more about an application than what it publishes.

How the console moves from a box down:

1. **A page of its own per domain of a deployment**, with the `Explorer` and a loader that reads
   only what that deployment carried, opened from the landscape.
2. **The box unfolds in place** on the landscape's page.

How long the documents are kept: as D-123 keeps a domain's, leaving
[#779](https://github.com/EmpoweredHouse/eh-os/issues/779) to its own decision; or a retention rule
settled here.

## Decision outcome

Chosen: the documents **carried by the deployment**, seen by **whoever may see the box**, on **a
page of their own per domain of a deployment**, **kept as D-123 keeps a domain's**, because it is
D-123's rule applied to finer documents: no new path, no new role, one picture tied to one
deployment, and the open questions of keeping left where they are already being decided.

- **What a deployment carries.** Besides one document per domain, one `graph.v1` document per
  contract (`"kind": "contract"`) and per process module (`"kind": "process"`) of those domains,
  each written by the pipeline from the same commit as the image and the manifest. They are
  optional, each one: a deployment with only its domains' documents draws its landscape as today,
  and a contract or a process module whose document it did not carry is drawn by the explorer as
  one it could not load, which the page says is not submitted. Never an overlay
  (`graph_overlay.v1`): what the log says stays in the application, as D-123 says.
- **The bounds.** A deployment carries at most **512** documents of every kind and version
  together, a document of a version EHOS skips included, each at most 1 MiB as today, and at most
  **32 MiB** in all, a limit of their own that the multipart body's reading holds as it reads
  (`EhosWeb.Plugs.DeploymentParts`), so a body past it is answered 413 and unrecorded, as one past
  a part's limit is. The number is set by what a real application needs with room: one with 27
  contracts, 4 process modules and one domain carries 32, and a contract's document is tens of
  kilobytes. D-123's bounds on each document (depth, lists, keys, values, reasons) are unchanged.
- **How EHOS reads them.** As a domain's document, in the same order: bounded before it is decoded,
  no NUL, a `schema` of the form `eh_os_contract.graph.v<n>`; a document of another version than 1
  is skipped as D-123 says. A document of version 1 is then of `"kind"` `domain`, `contract` or
  `process`, and validated against the schema `eh_os_contract_graph` carries, dropping what the
  schema does not know without refusing it. A deployment carries at most one document for each
  domain, each contract id and each process module id.
- **What it must agree with.** A contract's or a process module's document of version 1 is refused,
  with the deployment, unless the deployment carries a domain document of version 1 for the domain
  it names (its `domain`, the domain's module) and that document names it: a contract node whose
  `name` is the document's `contract`, or a process node whose `name` is its `process`. A domain's
  document is the index of what an application holds, so nothing reaches the explorer that the
  domain's picture does not lead to. D-123's rule of who may publish what holds for every document:
  a name published under, in a contract's document as in a domain's, begins with the application's
  name and a dot. A refusal is recorded as a refused deployment is, with its reasons.
- **What EHOS keeps, and for how long.** As D-123 keeps a domain's document: once per application,
  by a digest EHOS computes over the canonical form of what it keeps, never changed, each deployment
  naming the documents it carried, and kept as long as the application's manifest versions. A
  contract unchanged between deployments is kept once. A promotion and a rotation of secrets carry
  them as they carry a domain's. How long documents are kept and whether one deployment may add 32
  MiB stay [#779](https://github.com/EmpoweredHouse/eh-os/issues/779)'s question, which this record
  makes larger (below) and does not settle.
- **The landscape is unchanged.** It still joins only the domain documents of each application's
  latest `active` deployment the reader may see, so
  [#793](https://github.com/EmpoweredHouse/eh-os/issues/793) neither grows nor shrinks, and the
  promotion's check of its readers ([D-132](0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md))
  still reads only the domain documents. A contract's or a process module's document is read only
  when a reader enters its picture, one at a time, as the explorer asks for it.
- **Who sees it.** Whoever may see the application's box in that environment's landscape, and
  nobody else: a reader who may open the application's page there, which today is a holder of
  `ehos.application.register` or `ehos.application.deploy` there, with D-123's rule that an
  ephemeral environment holds nothing of an application but its own. They already see its manifest,
  its deployments and its domain's whole document in the landscape's panel; the code the pictures
  are drawn from is theirs to read too. A reader who may not see the application gets the same
  answer as for a deployment that does not exist, so a document's existence tells them nothing.
- **How the console gets there.** A page per domain of a deployment, its address naming the
  application, the environment, the deployment and the domain, renders the `Explorer` with a loader
  of EHOS's that answers only from the documents that deployment carried, and `{:ok, nil}` for
  every overlay: EHOS has no log, so the "Owner" reading shows the model in the client's words
  without the log's numbers. The landscape's panel opens a box's domain, or a contract drawn in it,
  on that page for the deployment the landscape drew, so the reader stays on the picture they came
  from while a later deployment is rolled out, and the page says which deployment it shows and
  whether a later one is `active`. An application's deployment in the console links to the same
  page. This needs, in `eh_os_contract_graph`, the landscape's panel to offer a host's link for a
  domain's box and its contracts, and the explorer to start at a contract or a process module it is
  given: changes of that package, asked for in eh-os-contract.
- **`ehosctl`.** A route of `/api/v1` returns one document a deployment carried, named as the
  `Loader` names it (a domain, a contract or a process module), under the same rule of who sees it,
  and `ehosctl` gets a command for it, with its row in [docs/ehosctl.md](../ehosctl.md), in the
  change that builds it. `ehosctl deploy --graph` sends every document the pipeline wrote, and the
  application template's workflow writes them all, in ehos-tools.
- **The editions.** It shows what an application declares and reasons about none of it, so it is
  the registry's, in the open edition ([D-20](../ADR.md#d-20)), as the landscape is.

*Not taken for now:* a scope of its own for the inner picture. It is the remedy if an installation
wants people who deploy an application to see its box but not its rules; nothing asks for that yet,
and a role nobody needs is one more to grant and to get wrong.

### Consequences

- Good, because an administrator studies every application of an environment from the console,
  from its box down to a unit's lifecycle, without running it or holding anything in it.
- Good, because the governance plane still calls no application, and every picture is of one
  deployment, kept while the application is down and in the environment's history after it.
- Good, because the console and the dashboard draw the same documents with the same explorer.
- Good, because contracts that do not change between deployments are kept once, so the common case
  adds little to what D-123 already keeps.
- Bad, because one deployment may now add up to 32 MiB of documents EHOS keeps for good, twice what
  D-123's 16 documents of 1 MiB allowed, which doubles the worst case of
  [#779](https://github.com/EmpoweredHouse/eh-os/issues/779) for a principal that already may
  deploy. Mitigation: deduplication by digest, the request rate limit on deploying, and #779, which
  decides a bound or a retention for both.
- Bad, because a contract's document names far more than a domain's: every command, query, rule,
  read model and scenario, each with a `source` and a label in the client's language that may name a
  person, kept for good and shown to whoever may see the application. Mitigation: none in EHOS beyond
  D-123's; the readers are the same people who already see its manifest and its domain's document.
- Bad, because a contract's or a process module's document is drawn only once the pipeline
  submits it: an application already deployed shows its box and nothing below it until a deployment
  from a pipeline that writes them becomes `active`, and a promotion or a rotation does not add
  them. Mitigation: the page says which documents the deployment did not carry.
- Bad, because the work spans three repositories: eh-os-contract (the landscape's panel opening a
  host's link, the explorer's starting place), ehos-tools (the template's workflow writing every
  document, `ehosctl deploy --graph` sending them, and the new read command) and EHOS.
- Bad, because the explorer shows no numbers from the log in the console, while the dashboard
  does: the two pictures agree on what is declared, not on what happened.
- Neutral: the inner picture is as true as the pipeline: EHOS cannot check that a contract's
  document describes the image beside it, as D-123 says of the domain's.

### Confirmation

What must be written in the change that builds it, beside D-123's confirmation:

- a deployment carrying a domain's document and its contracts' and process modules' documents
  keeps them all, and a promotion and a rotation carry them;
- a deployment of 513 documents, or of documents past 32 MiB in all, is refused, the first recorded
  with its reason and the second answered 413 and unrecorded;
- a contract's or a process module's document is refused, with the deployment, when the deployment
  carries no domain document of version 1 for its domain, when that document does not name it, when
  a second document names the same contract or process module, or when it publishes under a name
  that is not its application's;
- the console's page and the API answer a contract's document a deployment carried for a reader who
  may see the application in that environment, and the same not-found for one who may not and for a
  deployment that does not exist; for a document the deployment did not carry, the page says it was
  not submitted;
- the page's loader answers no overlay, and loads nothing the deployment did not carry;
- the landscape and D-132's check read no contract's or process module's document;
- the page raises no violation of the console's content security policy, as the landscape's does;
- the API's route is in [docs/ehosctl.md](../ehosctl.md), held to the router by
  `test/ehos_web/ehosctl_routes_test.exs`.

## Pros and cons of the options

### Carried by the deployment

- Good, because it is D-16's and D-123's rule: what EHOS knows of an application comes with what it
  deploys, and promotion and history follow it.
- Good, because the reading, the refusals and the keeping are D-123's, already built and reviewed.
- Bad, because the deployment's body grows, and its bounds with it.

### Submitted on a route of their own

- Good, because the deployment's body and bounds stay as they are.
- Bad, because the documents would arrive after the deployment was decided, so a deployment could
  be `active` with a picture that is not its own, or none, and a refusal of a document could no
  longer refuse the deployment that carried it.
- Bad, because it is a second route to authorize, rate and record for one deployment.

### Fetched from the running application

- Bad, for every reason D-123 gives: the template's applications do not mount the JSON API, EHOS
  would need a credential every application grants, the governance plane would reach into every
  workload, and the picture would be whatever answers now.

### Whoever may see the box

- Good, because it needs no new scope, and the readers already see the manifest and the domain's
  whole document.
- Bad, because someone who may deploy an application learns its rules without being given that on
  purpose.

### A narrower reader

- Good, because rules and queries could be kept from people who only deploy.
- Bad, because it is one more scope to grant and explain, for a separation nobody has asked for,
  and those who deploy an application usually read its code anyway.

### A page of its own per domain of a deployment

- Good, because the explorer is used as the package offers it, and the picture names the deployment
  it was drawn from.
- Bad, because the reader leaves the landscape to go down, and comes back to it by the path.

### The box unfolds in place

- Good, because the reader keeps the whole environment in view.
- Bad, because the landscape's canvas and the explorer are separate components, joining them is a
  larger change of the package, and a landscape of many applications with one opened is crowded.

## More information

Decided under [#878](https://github.com/EmpoweredHouse/eh-os/issues/878), asked for by the user on
22 October 2026 while checking Stage 16's landscape by hand. Emil agreed to the options proposed
there the same day, raising the bounds from 256 documents and 16 MiB to 512 and 32 MiB, and
accepted the record on 22 October 2026.

Related: [#779](https://github.com/EmpoweredHouse/eh-os/issues/779) (kept documents grow without
bound), [#793](https://github.com/EmpoweredHouse/eh-os/issues/793) (a landscape read's total),
[#875](https://github.com/EmpoweredHouse/eh-os/issues/875) (drawing what a promotion breaks).
eh-os-contract's side: the explorer and its loader,
[`explorer.ex`](https://github.com/EmpoweredHouse/eh-os-contract/blob/main/packages/eh_os_contract_graph/lib/eh_os_contract/graph_renderer/explorer.ex)
and [`loader.ex`](https://github.com/EmpoweredHouse/eh-os-contract/blob/main/packages/eh_os_contract_graph/lib/eh_os_contract/graph_renderer/loader.ex);
where a card leads,
[`places.ex`](https://github.com/EmpoweredHouse/eh-os-contract/blob/main/packages/eh_os_contract_graph/lib/eh_os_contract/graph_renderer/places.ex).

Revisit the reader if an installation asks to keep an application's rules from those who deploy
it, and the bounds if a real application comes near them.
