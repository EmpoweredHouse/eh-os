# Stage 16 · The landscape of applications

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests; the reasons, decisions
and evidence go on the issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything the
stage opens goes under the [Stage 16 milestone](https://github.com/EmpoweredHouse/eh-os/milestone/14); a step's issue is opened when the step starts, in
eh-os, also when its code is in ehos-tools (then ehos-tools has an issue of its own).

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · This plan, the stage in ROADMAP.md, the milestone | ☑ on `main` on 19 October 2026 | [milestone](https://github.com/EmpoweredHouse/eh-os/milestone/14); [#674](https://github.com/EmpoweredHouse/eh-os/issues/674) |
| 1 · EHOS's copy of the format, and the drawing package | ☑ merged on 19 October 2026 (`a862f33c`) | [#691](https://github.com/EmpoweredHouse/eh-os/issues/691); PR #695; follow-ups #701, EmpoweredHouse/eh-os-contract#377 |
| 2 · Reading a graph document | ☑ merged on 19 October 2026 (`0ce1d0fa`) | [#702](https://github.com/EmpoweredHouse/eh-os/issues/702); PR #707 |
| 3 · Keeping the documents with a deployment | ☑ merged on 20 October 2026 (`1377dcc6`) | [#774](https://github.com/EmpoweredHouse/eh-os/issues/774); PR #782; follow-ups #779, #780, #784 |
| 4 · The documents arrive with a deployment | ☑ merged on 20 October 2026 (`df367d12`) | [#785](https://github.com/EmpoweredHouse/eh-os/issues/785); PR #788; EmpoweredHouse/ehos-tools#361 for step 7; follow-ups #786, #787 |
| 5 · Reading a landscape | ☑ merged on 21 October 2026 (`f7407fa1`) | [#791](https://github.com/EmpoweredHouse/eh-os/issues/791); PR #795; follow-ups #793, #794 |
| 6 · The console's landscape | ☑ merged on 21 October 2026 (`bb552f48`) | [#799](https://github.com/EmpoweredHouse/eh-os/issues/799); PR #801 |
| 7 · The pipeline sends the documents, and `ehosctl landscape` (ehos-tools) | ☑ `ehosctl` 0.19.0 released; the template released as `ehos_app` 0.18.0 on 22 October 2026 | EmpoweredHouse/ehos-tools#361; PRs EmpoweredHouse/ehos-tools#367, EmpoweredHouse/ehos-tools#374, EmpoweredHouse/ehos-tools#393; follow-ups EmpoweredHouse/ehos-tools#372, EmpoweredHouse/ehos-tools#373 |
| 8 · The closing test | ☑ merged on 21 October 2026 (`536d8cda`) | [#820](https://github.com/EmpoweredHouse/eh-os/issues/820); PR #839; follow-ups #827, #835, #836, #845 |
| 9 · Close the stage | ◐ #701 in review: eh-os-contract v0.8.1 released; D-123's amendment accepted | [#701](https://github.com/EmpoweredHouse/eh-os/issues/701); PR #877; EmpoweredHouse/eh-os-contract#401, EmpoweredHouse/eh-os-contract#402 |

**Current:** step 9. Step 8's closing test (`test/cluster/landscape_test.exs`)
checks the landscape through the API and `ehosctl` on the local cluster, and passed on CI's Cluster
job; the console's page and its content security policy are checked by hand, the browser test of
[D-130](../adr/0130-the-cluster-tests-load-a-console-page-in-a-headless-chromium-driven-by-playwright-to-show-it-raises-no-content-security-policy-violation.md)
having been rejected. The stage's follow-ups are being settled before it closes.

**Next:**

1. #701's pull request (#877) merged, and #827's (#870), whose record D-133 the user accepted.
2. The user's: the console's landscape page checked by hand in a browser, for step 9's evidence.
3. The assistant's follow-ups in the milestone, each settled or knowingly carried before the stage
   closes.
4. Step 9: the evidence record.
5. The user's: #779 and #793, whether kept documents and what one read joins need bounds, under
   D-123.

## Context

What exists, and what does not:

- **eh-os-contract** writes a `graph.v1` document per contract, process module and domain
  (`mix eh_os_contract.graph`, `--domain <name>` for a domain's), and its package
  `eh_os_contract_graph` draws one in HEEx cards laid out by dagre, the same in an application's
  dashboard and wherever else a host mounts it. `EhOsContract.GraphRenderer.Landscape.join/1` joins
  several domains' documents into one landscape: a box per domain that publishes or subscribes, a
  card per name a fact is published under. `eh_os_contract_graph` is at 0.4.0 and depends on
  `phoenix_live_view` alone, not on the engine. The JSON Schema of the format,
  `graph.v1.json`, is in the engine's package (`eh_os_contract/priv/schema`), not in the drawing
  package. Its `graph-renderer.md` says, since 19 October 2026, that the Console takes the documents
  with a deployment (EmpoweredHouse/eh-os-contract#371).
- **EHOS** reads nothing of a contract but the application manifest: `POST /api/v1/deployments`
  (`EhosWeb.DeploymentController`) takes the manifest's own bytes as its body, read raw and bounded
  by `EhosWeb.Plugs.RawBody`; `Ehos.Applications.Manifest` bounds and decodes it; a deployment's
  state moves through `pending`, `activating`, `active`, `failed`, `superseded` and `withdrawn`
  (`Ehos.Deployments`), and earlier ones become `superseded` only when a later one becomes `active`.
  A promotion makes production's deployment from a candidate's; a rotation of secrets makes one from
  the deployment it replaces.
- **Who sees an application** in an environment: a holder of `ehos.application.register` or
  `ehos.application.deploy` there, with another application's ephemeral environments left out
  (`Ehos.Deployments.visible_environments/2`, D-98, #647).
- **The console** depends on `ehos_design` from ehos-tools by a commit pinned to its tag (D-72),
  and is served under a content security policy of `default-src 'self'`.
- **The template's pipeline** (ehos-tools) builds the image, writes the manifest and deploys with
  `ehosctl deploy`; it writes no graph document.

## The shape, decided on 19 October 2026

[D-123](../adr/0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md),
accepted by the user on 19 October 2026, settles it; the steps below follow it, and where they
differ the record wins. In short:

1. **The documents come with the deployment**, each domain's, written by the pipeline from the
   commit it builds. EHOS asks no running application for them.
2. **Bounded before anything reads them**, and refused, with the deployment, when malformed, past a
   bound, not a domain's, a second for one domain, failing EHOS's copy of the schema, or published by
   a domain other than the application's or under a name that does not begin with its name and a
   dot. A document of another version of the format is skipped, its number kept, and the
   deployment goes on.
3. **Kept once per application by a digest EHOS computes**, only what EHOS's copy of the format
   knows; each deployment names its documents and the versions it skipped, and promotions and
   rotations carry both.
4. **Joined when it is read**, from each application's latest `active` deployment in the
   environment, for the applications the reader may see, and kept nowhere. Beside the picture: the
   applications with no `active` deployment there, those that sent no documents, those whose
   documents are of a version EHOS did not read, and the domains with nothing on the wire.
5. **Drawn by `eh_os_contract_graph`** in the console, and returned by a route of `/api/v1` that
   `ehosctl` reads. In the open edition (D-20).

## Work in other repositories

- **ehos-tools**: step 7. The template's workflow writes each domain's document and `ehosctl deploy`
  sends it with the deployment; `ehosctl landscape` reads one. An issue there, and `ehosctl`'s and
  `ehos_app`'s releases with them.
- **eh-os-contract**: possibly step 1. If the test that holds EHOS's copy of `graph.v1.json` needs the
  schema the drawing package is built against, `eh_os_contract_graph` carries it, or names the
  engine's version it was built with; decided on step 1's issue, and an issue there if so.

## The steps

Each is a few lines until it starts; its issue then holds the detail.

### 0 · This plan, the stage in ROADMAP.md, the milestone

This file; the stage in the roadmap, before Stage 14; its row in `docs/TESTING.md`; the milestone,
with #674 under it. Ends with it on `main`.

### 1 · EHOS's copy of the format, and the drawing package

- `eh_os_contract_graph` 0.4.0 as a dependency, from eh-os-contract's commit tagged `v0.7.0`,
  pinned as `ehos_design` is (D-72). eh-os-contract is private, so every job that fetches the
  dependencies, and the image's build, also read it with the CI GitHub App's token.
- Its script imported into EHOS's bundle with its hook registered, and its stylesheet into EHOS's;
  its `NOTICE` and `LICENSE`, which carry dagre's, d3-zoom's and the d3 modules' notices, copied
  into the image.
- EHOS's copy of `graph.v1.json` in `priv/schemas/`, and a test that fails when it differs from the
  schema of the commit the dependency is pinned to, read from the dependency's own checkout.
- A page in development only, `/dev/graph`, drawing eh-os-contract's fixture documents under the
  console's content security policy, to see the canvas in a browser.
- Tests: the copy's; the canvas rendered by EHOS's endpoint sets no `style` attribute and carries
  no inline script or style.
- Depends on nothing. Ends with the canvas drawing a fixture in EHOS in development, with no
  violation of the policy in the browser's console.

### 2 · Reading a graph document

- `Ehos.Landscape.Document.read/2` (name settled on the issue): an application's name and one
  document's bytes in; what EHOS keeps and its digest, the number of a version it skips, or the
  reasons it refuses, out. It touches no table and no deployment.
- In order, as its issue says: a size in bytes, decoded; no NUL, before any reason quotes it;
  bounded in depth, list lengths, keys per object and lists and objects in all, then in each node or
  relation; a `schema` of the form `eh_os_contract.graph.v<n>`, another version skipped; for
  version 1, a domain's; what the copy of the schema does not know dropped, a node or relation
  holding such a value whole, and whatever names a dropped node with it; the rest validated against
  the copy node by node, stopping at the reasons enough; ids unique and the publisher rules (only the
  domain named as the application publishes, under names that begin with the application's name and
  a dot); the digest over the canonical form of what is kept (JCS, as a manifest's).
- Tests: each refusal and the skip from D-123's Confirmation, `my` under `my-shop.…` among them;
  eh-os-contract's fixture domains kept as they are; an unknown key, kind and value dropped; the
  worst document the bounds let through, timed.
- Depends on step 1. Ends with the module merged, nothing calling it yet.

### 3 · Keeping the documents with a deployment

- `Ehos.Deployments.deploy/5` takes a deployment's documents as bytes, and reads each with
  `Document.read/2` once the manifest names the application, before the decision's transaction
  opens: a bounded number of them, skipped ones counted, and one of version 1 for each domain. One
  refused refuses the deployment, recorded as a refused deployment is (FM-21), with its reasons,
  and nothing is kept.
- The tables: a document once per application by its digest, never changed; what each deployment
  carried, and the versions it skipped. A promotion's deployment names what its candidate named,
  a rotation's what the deployment it replaces named.
- Tests: a document deployed twice is kept once; each refusal of a set from D-123's Confirmation (a
  second of version 1 for a domain, too many with skipped ones counted, a `v2` holding a NUL); a
  promotion and a rotation carry the documents and the skipped versions, `v2` included; a teardown
  deletes none.
- Depends on step 2. Ends with `deploy/5` keeping a deployment's documents, no route sending them
  yet.

### 4 · The documents arrive with a deployment

- `POST /api/v1/deployments` takes the manifest and the documents in one request, as
  `multipart/form-data`: first a part `manifest`, its bytes as they are, then a part `graph` for each
  document. A body of `application/json` is the manifest alone, as today, so an `ehosctl` that
  sends no documents deploys as before and the oldest `ehosctl` EHOS serves in full does not move
  (the user, 20 October 2026).
- Each part read raw under a limit of its own, as `Plug.Conn.read_part_body/2` bounds it: the
  manifest's, and a document's; a part past it answered 413 and unrecorded; a request without one
  `manifest` part, or with a part of another name, 422 and unrecorded; what `deploy/5` refuses of
  the documents answered as a refused manifest is.
- `docs/ehosctl.md`'s row for the route, held by the router's test, and the ehos-tools issue for
  `ehosctl deploy` sending them (step 7).
- Depends on step 3. Ends with a deployment through the API keeping its documents.

### 5 · Reading a landscape

- `Ehos.Landscape.of_environment/2`, behind the console and `/api/v1`: the applications that have a
  deployment in the environment and that the reader may see there, by D-98's rule as
  `Deployments.visible_environments/2` applies it, from the scopes read once; each one's latest
  `active` deployment's documents, read in one query; `EhOsContract.GraphRenderer.Landscape.join/1`;
  and what is said beside the picture: the applications with no `active` deployment there, those
  whose `active` one carried no documents, the versions of the format each did not read, and the
  domains with nothing published or subscribed. Nothing joined is kept, and a read is not recorded.
- `GET /api/v1/environments/:name/landscape`, answering the landscape document and the
  lists beside it, 404 for an environment the caller cannot name; its row in `docs/ehosctl.md`
  (EmpoweredHouse/ehos-tools#361).
- Tests: a reader bound on one application sees its boxes and none of another's, beside the picture
  included, except as the beginning of a name it subscribes to; one bound on an application sees
  nothing of another application's ephemeral environment; with a later deployment `pending`,
  `activating` or `failed`, the earlier one's documents; once a rotation is `active`, the documents
  it carried; with none `active`, the application named beside the picture; the read's cost with
  many applications measured.
- Depends on step 3. Built on documents a test writes.

### 6 · The console's landscape

- `/environments/:name/landscape`, a page per environment, open to whoever may read the landscape
  there (`Deployments.landscape_environment/2`), drawing `Landscape.of_environment/2` with the
  package's canvas and the lists beside it; a box's application leads to the application's page.
  Linked from the environment's page and from each environment of an application's page.
- The canvas's script loaded only by the pages that draw: esbuild's splitting, the console's
  bundle loaded as a module, and the hook importing the package on its first mount, so the
  console's one bundle stops carrying it.
- Tests: the page for a reader who sees two applications and one who sees one; a reader who may see
  nothing there is sent away, recorded; the bundle without the package's code; no violation of
  the content security policy in a browser.
- Depends on steps 1 and 5.

### 7 · The pipeline sends the documents, and `ehosctl landscape` (ehos-tools)

- `ehosctl deploy --graph <file>`, given once for each domain's document, sends them with the
  manifest in step 4's shape, `multipart/form-data` with the manifest first; without `--graph` it
  sends the manifest alone, as before. `ehosctl landscape --env E`: the landscape as step 5's route
  answers it, printed as the applications drawn, each name on the wire with who publishes and who
  subscribes, and what is said beside the picture; `--json` as the API answers it. Released as
  `ehosctl`'s next version.
- Then the template's workflow writes its domain's document beside the manifest
  (`mix eh_os_contract.graph --output`) and the preview's deployment sends it with that `ehosctl`;
  released as `ehos_app`'s next version.
- The issue is EmpoweredHouse/ehos-tools#361; the decisions go on it.
- Depends on steps 4 and 5. Ends with both released.

### 8 · The closing test

On the local cluster, in `test/cluster/`, with the released `ehosctl`:

1. two applications are deployed to one environment with their domain documents, one publishing a
   name the other subscribes to, and the landscape draws both boxes and the arrow between them;
2. a reader bound on one of them sees its box, and the other's name only as the beginning of the
   name it subscribes to, through the API and with `ehosctl landscape` (P-4), and in the console,
   checked by hand in a browser;
3. a deployment carrying a document published under another application's name is refused and
   recorded, and keeps nothing;
4. a deployment carrying a document of a later version is kept, and its application is named beside
   the picture with that version;
5. while a later deployment of one application rolls out and after it fails, the landscape draws
   the earlier one's documents;
6. the landscape page raises no violation of the content security policy, checked by hand in a
   browser (the user, 21 October 2026, rejecting the browser test of D-130).

**It ends** when the Cluster job passes and the stage's row in `docs/TESTING.md` holds.

### 9 · Close the stage

Before it, [#701](https://github.com/EmpoweredHouse/eh-os/issues/701): EHOS reads `graph.v1`'s
schema from the package it pins, and its own copy goes, with D-123 amended (the user, 19 October
2026). Then the evidence record from the milestone's closing comments, the roadmap's status line,
and the milestone closed.

## Not in this stage

- Checking a change against the landscape, a reader left behind or a publication gone: the
  reasoning across applications D-20 puts in the edition for an organization, and the roadmap's
  "Safe change".
- A kept join, remembered by its documents' digests: D-123's remedy for when reads grow slow.
- A landscape of an earlier moment, from the history of what each deployment declared.
- What an application's log says over its graph (`graph_overlay.v1`), and a contract's or a process
  module's own document: they stay in the application.
- Facts crossing between applications: the landscape draws declarations, delivery is D-41's.

## Risks

- **Text another application wrote, drawn in the console.** Labels and sources are free text.
  Mitigated by HEEx escaping, `default-src 'self'`, the bounds of step 2 and keeping only the
  format's keys; step 1's and step 6's tests hold the policy.
- **A change to `ehos.api`.** Step 4 changes what `ehosctl deploy` sends; an `ehosctl` older than
  the change must still deploy, or the oldest one EHOS serves in full moves, said in the release.
- **A read that grows with the number of applications.** Every read joins one deployment's
  documents per visible application; step 5 measures it.
- **Personal data kept for good.** A document's `source` may name a person; D-123 keeps documents
  as long as manifest versions and accepts that. Nothing in this stage erases one.
- **Nothing to draw until pipelines send documents.** Until step 7 is released and applications are
  deployed again, the landscape names applications that sent none; the console says so beside the
  picture.
