# Going down into an application from the landscape

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests; the reasons, decisions
and evidence go on the step's issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything
this plan opens goes under the [Inside an application milestone](https://github.com/EmpoweredHouse/eh-os/milestone/17).
It runs beside the stages, as the user decided on 22 October 2026, so that Stage 14 is not held
up; it builds [D-134](../adr/0134-a-deployment-also-carries-its-contracts-and-process-modules-graph-documents-and-the-console-opens-an-application-s-domain-from-the-landscape-drawn-from-that-deployment.md),
accepted the same day under [#878](https://github.com/EmpoweredHouse/eh-os/issues/878), which
holds the whole of what the plan is for and closes with its last step.

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The decision | ☑ | [#878](https://github.com/EmpoweredHouse/eh-os/issues/878); D-134 in [#880](https://github.com/EmpoweredHouse/eh-os/pull/880) |
| 1 · The package opens a domain from the landscape and writes every document at once | ☑ | EmpoweredHouse/eh-os-contract#404; EmpoweredHouse/eh-os-contract#405, released in v0.9.0 (`eh_os_contract_graph` 0.6.0, `eh_os_contract` 0.9.0) |
| 2 · A deployment carries its contracts' and process modules' documents | ☑ | [#884](https://github.com/EmpoweredHouse/eh-os/issues/884); [#886](https://github.com/EmpoweredHouse/eh-os/pull/886); follow-up [#885](https://github.com/EmpoweredHouse/eh-os/issues/885), the cost of reading documents at D-134's bounds, the user's to decide |
| 3 · The template's pipeline writes and sends every document | ☑ | EmpoweredHouse/ehos-tools#402; EmpoweredHouse/ehos-tools#405 in `ehosctl` 0.23.0, EmpoweredHouse/ehos-tools#414, `ehos_app` 0.19.0 and `ehosctl` 0.24.0 (EmpoweredHouse/ehos-tools#420, EmpoweredHouse/ehos-tools#421, EmpoweredHouse/ehos-tools#423, EmpoweredHouse/ehos-tools#425) |
| 4 · The console and `ehosctl` go down into a deployment's domain | ☑ | [#890](https://github.com/EmpoweredHouse/eh-os/issues/890); [#901](https://github.com/EmpoweredHouse/eh-os/pull/901), [#927](https://github.com/EmpoweredHouse/eh-os/pull/927), [#929](https://github.com/EmpoweredHouse/eh-os/pull/929); `ehosctl graph` in EmpoweredHouse/ehos-tools#417; follow-ups EmpoweredHouse/eh-os-contract#409 and EmpoweredHouse/eh-os-contract#414 |

**Current:** the plan is done (22 October 2026). EHOS 0.18.0 takes a deployment's contracts' and
process modules' documents and draws a deployment's domain from the landscape, `ehos_app` 0.19.0 and
`ehosctl` 0.24.0 write, send and read them, and the user walked through it on the local cluster.
What it left: how readily the explorer shows a reader the way down
(EmpoweredHouse/eh-os-contract#414) and what it holds in memory
(EmpoweredHouse/eh-os-contract#409), and the cost of reading documents at D-134's bounds,
the user's to decide (#885), which is not this plan's.

## Context

On 22 October 2026, checking Stage 16's landscape by hand on the local cluster, the user asked why
commands, events and queries are not shown. The landscape draws each application as a box holding
only the contracts that publish or subscribe, and the facts between them. An installation's
administrator does not run each application and should not have to open every one to learn how it
works: they want to go from a box down into its contracts, a contract's commands, events, rules,
read models and queries, a unit's lifecycle and a process module's stages.

What is there to build on:

- `eh_os_contract_graph` draws every one of those pictures, and its
  `EhOsContract.GraphRenderer.Explorer` moves between them, getting each document from a
  `Loader` the host implements. The application's own dashboard uses it.
- EHOS already takes, reads, refuses and keeps a domain's `graph.v1` document with a deployment
  ([D-123](../adr/0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md),
  `Ehos.Landscape`), carries it through a promotion and a rotation of secrets, and draws the
  landscape for whoever may open an application's page in an environment.

What is missing is what D-134 decides: a deployment also carries its contracts' and process
modules' documents (at most 512 documents and 32 MiB in all), each named by its domain's; whoever
may see a box sees what is in it; a page per domain of one deployment draws them with the
explorer, opened from the landscape; the API and `ehosctl` give the same.

## Steps

### 1 · The package opens a domain from the landscape and writes every document at once

eh-os-contract, an issue there under its own programme, linked from this row; released as a
version of `eh_os_contract_graph` and `eh_os_contract`.

- The landscape's panel offers, for a domain's box and for a contract drawn in it, a link the host
  gives (a function of the application, the domain and the contract), so a host can open it on a
  page of its own. Without one, the panel stays as it is.
- The explorer starts at a contract or a process module it is given, not only at the domain.
- `mix eh_os_contract.graph` writes every document of an application, its domains', contracts' and
  process modules', into a directory in one run, so a pipeline does not boot the project once per
  document.
- Done when the package's tests open a domain from a landscape through a host's link, start the
  explorer at a contract, and the task writes a fixture application's every document; and a
  version with them is released.

### 2 · A deployment carries its contracts' and process modules' documents

eh-os. Depends on nothing; the documents can be written by hand for its tests.

- `Ehos.Landscape` takes documents of `"kind"` `contract` and `process` as well as `domain`; the
  number a deployment may carry goes from 16 to 512, and a limit of 32 MiB in all is held as the
  multipart body is read (`EhosWeb.Plugs.DeploymentParts`), answered 413 and unrecorded past it.
- A contract's or a process module's document of version 1 is refused, with the deployment, unless
  a domain document of version 1 the same deployment carries names it, and when a second names the
  same contract or process module; D-123's rule of who may publish what holds for it.
- What is kept, how a promotion and a rotation carry it, and what the landscape joins stay as
  D-123 has them: the landscape and D-132's check read only domain documents.
- `POST /api/v1/deployments`'s documentation and `docs/ehosctl.md` say what the `graph` parts may
  now be; `ehosctl deploy --graph` needs no change to send them, which step 3 checks.
- Done when D-134's confirmation for taking, refusing and keeping the documents passes, and
  #779 (kept documents grow without bound) says what the new bounds make of its worst case.

### 3 · The template's pipeline writes and sends every document

ehos-tools, an issue there linked from this row. Depends on step 2 being on an installation the
pipeline deploys to, and on step 1's release for writing every document in one run.

- The application template's workflow writes every document with step 1's task and passes them to
  `ehosctl deploy --graph`, which sends each as a `graph` part.
- `ehosctl deploy` says, before it sends them, how many documents and how many bytes it sends,
  and refuses locally past D-134's bounds with the same words EHOS would answer.
- Done when an application made from the template, deployed by its pipeline to the local cluster,
  has a deployment that carries its domain's, contracts' and process modules' documents.

### 4 · The console and `ehosctl` go down into a deployment's domain

eh-os, and ehos-tools for the command. Depends on steps 1 and 2.

- A console page per domain of a deployment, its address naming the application, the environment,
  the deployment and the domain, renders the explorer with a loader that answers only from the
  documents that deployment carried and gives no overlay. It says which deployment it shows,
  whether a later one is `active`, and which contracts or process modules the deployment did not
  carry a document for.
- The landscape's panel opens a box's domain, or a contract drawn in it, on that page for the
  deployment the landscape drew; an application's deployment links to the same page.
- Who sees it: whoever may open the application's page in that environment; anyone else, and a
  deployment that does not exist, get the same not-found.
- A route of `/api/v1` returns one document a deployment carried, named as the `Loader` names it,
  and `ehosctl` gets a command for it, with its row in `docs/ehosctl.md`.
- The landscape's architecture page moves "Going down into an application" from decided to built.
- Done when, on the local cluster, a person who may see an application opens its box in the
  landscape and goes down to a contract's commands, events and queries and a unit's lifecycle,
  drawn from its active deployment; the same documents come through the API and `ehosctl`; the
  page raises no violation of the console's content security policy; and #878 closes.

## Not in this plan

- The log's numbers in the console's pictures: EHOS has no application's log, and D-123 keeps the
  overlay in the application.
- A scope of its own for the inner picture: D-134 leaves it until an installation asks to keep an
  application's rules from those who deploy it.
- How long documents are kept and the total a landscape read joins: #779 and #793, under Stage 16,
  decided apart.
- Drawing what a promotion breaks: #875.
