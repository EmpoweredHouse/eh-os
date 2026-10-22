# Evidence · Stage 16 · The landscape of applications

The record that closes Stage 16, per [TESTING.md](../TESTING.md#evidence). Every result cites a
build, a run, an issue or a pull request.

**Status: closed** on the merge of this record. The stage's code is released in EHOS 0.14.0 to
0.17.0: 0.14.0, tag `v0.14.0` on `20a6290f`, carries steps 1 to 6, and 0.17.0, tag `v0.17.0` on
`00432354`, the closing test and the follow-ups merged before it. What came after 0.17.0 is on
`main` and carried by the next release: #827, #701, #847 and the landscape's list of
applications. The
template's part is released in `ehos_app` 0.18.0 and `ehosctl` 0.19.0. Each step's record of
decisions and proof is its issue under the
[Stage 16 milestone](https://github.com/EmpoweredHouse/eh-os/milestone/14), from step 1's (#691)
to step 8's (#820), and EmpoweredHouse/ehos-tools#361 for step 7. The plan is
[stage-16-the-landscape-of-applications.md](../plans/stage-16-the-landscape-of-applications.md).

## Build identity

| Item | Value |
| --- | --- |
| EHOS | `main` at `81fba83f`, the merge of PR #880 (D-134's record), which holds the closing test (PR #839, `536d8cda`, merged on 21 October 2026), #827's change (PR #870), #701's (PR #877) and PR #879. The closing test passed on two pull requests' Cluster jobs: PR #877's [run 39736717514](https://github.com/EmpoweredHouse/eh-os/actions/runs/39736717514) on `07a52dea`, every job passed, Cluster 198 passed and 1 skipped, with `eh_os_contract_graph` 0.5.0 and the invented fixtures; and PR #870's [run 39722624526](https://github.com/EmpoweredHouse/eh-os/actions/runs/39722624526), attempt 2, on `2d9647e9`, every job passed, Cluster 198 passed and 1 skipped. That run's first attempt failed in Cluster only, on the download of `ehosctl` timing out (#867). `main`'s run 39753288532 on `f0bc39b8`, PR #879's merge and the last change to code, passed Check; Cluster runs on `main` only when started by hand (D-74) |
| EHOS releases | 0.14.0, `v0.14.0` on `20a6290f`, steps 1 to 6; 0.15.0, `v0.15.0` on `dab07970`, and 0.16.0, `v0.16.0` on `d1678220`, carrying them unchanged; 0.17.0, `v0.17.0` on `00432354`, published on 22 October 2026, with the closing test and #786, #794 and the other follow-ups below |
| `eh_os_contract_graph` | 0.4.0, from eh-os-contract's `v0.7.0` on `ad9b2b06`, from step 1; 0.5.0, from `v0.8.1` on `a16100a5` (EmpoweredHouse/eh-os-contract#402), since PR #877, which carries `graph.v1.json` and holds it to the engine's (EmpoweredHouse/eh-os-contract#400, #401) |
| `ehosctl` | 0.19.0, tag `v0.19.0` on ehos-tools `a0d172cd`: `deploy --graph` and `landscape` (EmpoweredHouse/ehos-tools#367). The closing test runs it, pinned by SHA-256 in `Ehos.Dev.Ehosctl` |
| `ehos_app` | 0.18.0, tag `ehos_app-v0.18.0` on ehos-tools `ddd5f2da` (EmpoweredHouse/ehos-tools#393), 22 October 2026: the template's workflow writes each domain's graph document beside the manifest, and a pull request's preview sends it with `ehosctl deploy --graph`. EmpoweredHouse/ehos-tools#361 closed with it |
| The applications on the cluster | `orders` and `dispatch`, two copies of ehos-ledger's image under names of their own, each with its manifest and a domain document made from eh-os-contract's `ledger` fixture, deployed by the closing test to an ephemeral environment of no application, `landscape-<run>` |
| The user's installation | EHOS on Oracle Cloud, with [EmpoweredHouse/tryout](https://github.com/EmpoweredHouse/tryout) moved to `ehos_app` 0.18.0 (EmpoweredHouse/tryout#6) |

## Required to close the stage

From [TESTING.md, "What closes each stage"](../TESTING.md#what-closes-each-stage), row 16. The
cluster tests ran in the Cluster job of the runs above; the rest run in Check on every pull request.

| Check | Result | Build | Notes |
| --- | --- | --- | --- |
| D-123's confirmation | pass, one item in part | `07a52dea`, run 39736717514; Check | Below |
| FM-21 for a deployment refused for its graph documents, through the API and `ehosctl` | pass | `07a52dea`, run 39736717514 | `landscape_test.exs`, "a document published under another application's name is refused through the API and ehosctl, recorded, and keeps nothing": 422 with the reason through the API, exit 2 with the same reason through `ehosctl deploy`, two refusals recorded with `ehos.application.deploy` and the reason, and no deployment or document kept. In Check, `deployment_documents_test.exs`, "is 422 for a refused document, with its reasons, and records it", and `keeping_test.exs`, "a deployment refused for its graph documents keeps neither, and is recorded" |
| P-4 for reading a landscape through the API and `ehosctl` | pass | `07a52dea`, run 39736717514 | `landscape_test.exs`, "the API and ehosctl show each reader the same landscape": `ehosctl landscape --json` equals the API's answer for the deployer and for the reader bound on one application. One function, `Ehos.Landscape.of_environment/2`, behind the API's route and the console's page |
| … and the console's page checked by hand: the same applications drawn and named for the same reader | pass, in part | the local cluster, 22 October 2026 (#820) | By hand, signed in as a person bound `ehos.platform_operator`, `/environments/landscape/landscape` drew `orders` and `dispatch`, the card of `orders.month.booked.v1` with its arrows, and named `orders`' version-2 documents beside the picture, as the API and `ehosctl` answered in the closing test. The reader bound on one application was not checked by hand; in Check, `landscape_live_test.exs`, "draws for a reader bound on one application its box, and of another only a name it hears" |
| A reader shown no box, contract or name of an application they may not open, beside the picture included | pass | `07a52dea`, run 39736717514; Check | `landscape_test.exs`, "a reader bound on the subscriber alone sees its box, and the publisher only in the name it subscribes to": no box, contract or line beside the picture names the publisher. In Check, `reading_test.exs`, "a reader bound on one application sees its box, and of another only a name it hears" and "another application's ephemeral environment shows nothing of this one"; `landscape_controller_test.exs`, "is 403 alike, to a reader bound on one application, for another's ephemeral one" |
| The console's landscape page draws it and raises no violation of its content security policy, checked by hand in a browser | pass | the local cluster, 22 October 2026 (#820) | The page above drew both boxes, and the browser's console showed no content security policy violation after a reload. In Check, `landscape_live_test.exs`, "draws nothing the content security policy forbids" (no `style` attribute, no inline script or style), and `graph_bundle_test.exs`. On the user's installation, `/environments/tryout-pr-6/landscape` drew `tryout` (the roadmap's "done when", below) |

### D-123's *Confirmation*

D-123 is amended three times at its top. Two touch these items: since 22 October 2026 (#701,
PR #877) EHOS keeps no copy of `graph.v1.json` and reads the schema from the
`eh_os_contract_graph` it pins, so the copy's test went; and
[D-134](../adr/0134-a-deployment-also-carries-its-contracts-and-process-modules-graph-documents-and-the-console-opens-an-application-s-domain-from-the-landscape-drawn-from-that-deployment.md),
accepted on 22 October 2026, adds documents a deployment carries and changes nothing this stage
built ([#878](https://github.com/EmpoweredHouse/eh-os/issues/878), beyond it). The third,
[D-132](../adr/0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md),
is the collision check of #725, outside this stage. The test files are in `test/ehos/landscape/`
unless named otherwise.

| Item | Tests |
| --- | --- |
| A deployment with domain documents keeps them once per digest EHOS computes, without a key, kind or value the schema does not have | `keeping_test.exs`, "keeps each once for its application, by EHOS's digest, however often deployed"; `document_test.exs`, "eh-os-contract's fixture domains are kept whole, named by EHOS's own digest", and the tests under "what EHOS does not know is dropped" |
| One carrying a document past a bound, not JSON, holding a NUL, with a `schema` not of the format's form (`v0`, `v01`, `v1.0`, `V2`, past 9999), of version 1 and not a domain's, a second of version 1 for one domain, failing the schema, or publishing under a name not its application's and a dot (`my` under `my-shop.…`) is refused with its reasons, keeps neither, and is recorded | `document_test.exs`, under "a document refused": "past the size EHOS reads", "not JSON, or not an object", "nesting past the bound, a list too long, an object of too many keys", "holding a NUL, in a version EHOS would read or one it would skip", "with a schema not of the format's form" (`v0`, `v01`, `v1.0`, `V2`, `v10000`), "of version 1 and not a domain's", "failing the schema, with the place of each reason", "publishing under a name that begins with another application's, my under my-shop"; `keeping_test.exs`, "for a second document of version 1 for one domain" and "for a document that publishes under another application's name", each keeping neither and recorded; through the API, `test/ehos_web/controllers/deployment_documents_test.exs`, "is 422 for a refused document, with its reasons, and records it"; on the cluster, the FM-21 test above |
| A request past the documents' own limit is answered 413 | `test/ehos_web/controllers/deployment_documents_test.exs`, "is 413 for a document past its limit" and "is 413 for a document several times its limit", unrecorded |
| A deployment carrying `eh_os_contract.graph.v2` is kept without it and names 2 once; a `v2` holding a NUL is refused; both versions past the limit on their number are refused | `keeping_test.exs`, "of another version keeps none of them, and names the number once", "for a document of version 2 that holds a NUL", "for more documents than a deployment carries, skipped ones counted"; `document_test.exs`, "a document of another version of the format is skipped, its number kept" |
| Its application is named beside the picture with that version | `reading_test.exs`, "says beside the picture what it leaves out, and why"; on the cluster, `landscape_test.exs`, "a document of a later version of the format is kept, and its application is named beside the picture" |
| A promotion or a rotation made from it names the number too, also once EHOS reads `v2` | in part: `test/ehos/promotions_test.exs`, "names the candidate's graph documents and the versions it skipped (D-123)", and `test/ehos/deployment_secrets_test.exs`, "names the graph documents and skipped versions of the deployment it replaces (D-123)", carry `[2]` from what was kept, never by reading the documents again. No EHOS reads `v2` yet, so a promotion made after one does is not shown |
| A domain's document of version 1 and one of version 2: the domain drawn from the first, version 2 named | `keeping_test.exs`, "of a domain in version 1 and version 2 keeps the first and names the second"; `reading_test.exs`, "says beside the picture what it leaves out, and why"; on the cluster, the later-version test above, which draws the publisher from its version 1 |
| A test fails when EHOS's copy of `graph.v1.json` differs from the package's | Gone with the copy (the amendment). eh-os-contract holds the package's schema to the engine's: `packages/eh_os_contract_graph/test/schema_test.exs` there, "the schema it carries is the engine's graph.v1" (EmpoweredHouse/eh-os-contract#401). EHOS reads it from `EhOsContract.GraphRenderer.schema_path/0` at compile time (`Ehos.Landscape.Document`) |
| The worst document the bounds let through is timed, its reasons included | `document_bounds_test.exs`, the seven tests under "the worst documents the bounds let through" (#713, #720) |
| A landscape joins, for each application the reader may open and no other, none in another application's ephemeral environment, the latest `active` deployment's documents: the earlier one's with a later `pending`, `activating` or `failed`; with none `active`, no box, named as having no `active` deployment; after a rotation, the documents it carried | `reading_test.exs`, "joins the applications' domains where one publishes what another subscribes to", "is the latest active one, not one rolled out after it or one that failed", "says beside the picture what it leaves out, and why" (`failing` drawn nowhere and named only as having no `active` deployment), "once a rotation is active, is the rotation, with the documents it carried", "another application's ephemeral environment shows nothing of this one"; on the cluster, `landscape_test.exs`, "while a later deployment rolls out and after it fails, the earlier one's documents are drawn" |
| Neither the picture nor what is beside it names another application, except as the beginning of a name a visible one subscribes to | As in the row on what a reader is shown, above |
| The console's page sets no `style` attribute and raises no violation under `default-src 'self'` | `test/ehos_web/live/landscape_live_test.exs`, "draws nothing the content security policy forbids"; `test/ehos_web/live/dev_graph_live_test.exs`; in a browser, by hand, as above ([D-130](../adr/0130-the-cluster-tests-load-a-console-page-in-a-headless-chromium-driven-by-playwright-to-show-it-raises-no-content-security-policy-violation.md) rejected) |
| The API's route is in `docs/ehosctl.md`, held to the router | `test/ehos_web/ehosctl_routes_test.exs`; the row `GET /api/v1/environments/:name/landscape` |

## The roadmap's "done when"

From [ROADMAP.md, Stage 16](../ROADMAP.md#stage-16--the-landscape-of-applications).

| Part | Result | Notes |
| --- | --- | --- |
| Two applications deployed by the template's pipeline to one environment are drawn with the arrow between what one publishes and the other subscribes to | pass, in part | On the cluster, `landscape_test.exs`, "two applications deployed with their documents are drawn as two boxes and the arrow between them": `orders` and `dispatch`, deployed with `ehosctl deploy --graph` 0.19.0, the command the template's pipeline runs, but not by the pipeline. On the user's installation, `tryout`'s pull request's preview, deployed by its pipeline with `ehosctl deploy --graph` to the ephemeral environment `tryout-pr-6`, is drawn at `/environments/tryout-pr-6/landscape`: one box, the contract `Entries`, and its publications `tryout.entry.flagged.v1` and `tryout.entry.recorded.v1`. With one application there, no arrow between applications is drawn on the installation (Deviations) |
| A reader bound on one sees nothing of the other but the name it subscribes to | pass | Above |
| A document published under another application's name refuses its deployment, recorded | pass | FM-21, above |

## Found by the stage and fixed in it

- **The worst document's timing** failed on a busy CI runner, and two timings timed less than their
  names said (#713, PR #718; #720, PR #733).
- **`deploy/5` took an approver from its caller**, which only a promotion should give (#780, PR
  #855).
- **The tests' cleanup of committed rows** missed tables that name an application or a deployment
  (#784, PR #858).
- **A caller who may deploy nowhere** still made EHOS read a deployment's whole multipart body: it
  is answered before the parts are read (#786, PR #852).
- **Two tests failed now and then under load**, the listener's IPv6 /64 count and the egress proxy's
  tunnel (#787, PR #861).
- **EHOS's API answered without `nosniff`**, and one route now returns text other applications
  wrote (#794, PR #848).
- **Two pull requests could merge migrations of the same version**, which happened to `main` during
  step 6 (#808, PR #860).
- **An ephemeral environment of no application could never be taken down** once something was
  deployed there, as the closing test's is:
  [D-133](../adr/0133-an-ephemeral-environment-of-no-application-is-taken-down-whole-by-whoever-holds-ehos-environment-manage-and-expires-like-any-other.md),
  accepted by the user, takes it down whole and lets it expire (#827, PR #870).
- **The cluster tests' request helper retried a POST** EHOS may already have acted on (#836, PR
  #849).
- **Replacing markdownlint's install** left a moment with none, and lost the old one when it failed
  (#845, PR #859).
- **CI's Cluster job could fail installing the released EHOS**, OpenBao never becoming ready (#862,
  PR #864).
- **EHOS kept its own copy of `graph.v1.json`**: it reads the schema from the package it pins, and
  D-123 is amended (#701, PR #877; EmpoweredHouse/eh-os-contract#400, #401, #402).
- **The console's LiveView socket was served over plain HTTP** before ForceSSL redirected: it is
  redirected now, from a wrapper of the endpoint's `call/2` (#847, PR #881).
- **The landscape's list of applications** had a space before each comma (PR #879).

## Carried

Moved to the *Hardening* milestone on 22 October 2026, each with a comment on why:

- #779, kept graph documents grow without bound, and nothing in EHOS can remove one; and #793, a
  landscape read joins every visible application's documents with no bound on their total. Both
  are the user's decisions under D-123, best taken with #878 (D-134);
- #835, the log-in form can post an empty password when it is submitted right after it is filled;
- #851, a deployer still makes EHOS read the parts before a 409 for production, an unpinned image or
  a refused commit;
- #853, a stated commit and ref are checked only by the API's controller, not where a deployment
  keeps them;
- #854, a promotion's approver travels in the same options as a deployment caller's;
- #857, the tests' removal of the people they made deletes a fixed list of tables;
- #863, the Cluster job keeps every image it builds three times on the runner's disk;
- #867, the cluster tests download `ehosctl` on every run, and a slow GitHub answer fails them;
- #871, a cluster test's kept environment of the wrong kind fails with a bare match error.

In the other repositories:

- EmpoweredHouse/eh-os-contract#377, nothing checks that `eh_os_contract_graph`'s vendored
  JavaScript is what its `NOTICE` says;
- EmpoweredHouse/ehos-tools#372, the template's workflow writes one domain's graph document, and
  fails `check` once a project has two; EmpoweredHouse/ehos-tools#373, an `ehos_app` release cannot
  say which EHOS its workflow needs.

Beyond the stage:

- #878, going from an application's box in the landscape down into its contracts, decided by D-134
  (PR #880);
- #875, showing on the landscape what a promotion breaks, keeps and adds for the other
  applications (*Safe change*).

## Deviations

- **The console's page and its content security policy were checked by hand**, not by a test: the
  user rejected the browser test of D-130 on 21 October 2026 as more than the check is worth (#820).
  Nothing automated loads the page in a browser; the LiveView tests check what it renders.
- **The closing test deploys with `ehosctl`, not through the template's pipeline.** Its two
  applications are copies of ehos-ledger's image deployed with the released `ehosctl deploy
  --graph`, the command the pipeline runs (#820). The pipeline itself is shown on the user's
  installation with one application, `tryout`, so the arrow between two applications is shown on
  the local cluster and in the closing test, not on the installation.
- **One ephemeral environment of no application holds both applications**, not production: an
  application's own ephemeral environment holds it alone, and production is reached only by
  promotion (#820). Taking that environment down needed D-133 (#827).
- **D-123's test of EHOS's copy of the schema is held in eh-os-contract**, since the copy went
  (#701), as the amendment says.
- **A promotion made after EHOS reads `v2`** is not shown, since no EHOS does yet; the versions
  carried are copied from what was kept, which is what the item asks for.
