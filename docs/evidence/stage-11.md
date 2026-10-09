# Evidence · Stage 11 · The people directory

The record that closes Stage 11, per [TESTING.md](../TESTING.md#evidence). Every result cites a
build, never a date alone.

**Status: closed** on the merge of this record, and released as EHOS 0.4.0 (`v0.4.0`), with the
user's yes, on 9 October 2026. 0.4.0 carries Stages 10, 11 and 12, and the role picker from
`ehos_design` 0.2.0 (PR #302).
Each step's record of decisions and proof is its issue under the
[Stage 11 milestone](https://github.com/EmpoweredHouse/eh-os/milestone/3), from step 1's issue
(#229) to step 10's (#299), with eh-os-contract#252 for step 8.

## Build identity

| Item | Value |
| --- | --- |
| EHOS | `main` at `0c0e04d`, the merge of PR #300, which closed step 10. CI's Cluster job passed on #300's head in [run 37848846828](https://github.com/EmpoweredHouse/eh-os/actions/runs/37848846828), with every other job of that run |
| EHOS on Stage 10's server | `ghcr.io/empoweredhouse/ehos@sha256:ddccb1d2…`, built on `4b744af`, where step 9 ran (#294). It predates #296's role picker |
| The contract | [EmpoweredHouse/eh-os-contract](https://github.com/EmpoweredHouse/eh-os-contract) `main` at `7e6b8c9`, the merge of its PR #253, with `EhOsContract.Auth.People` and `ehos.manifest/v3`. It has no tag, by the user's choice: a tag would release the engine's unreleased work too (eh-os-contract#252). Applications pin the commit |
| The application on the server | [EmpoweredHouse/appunite-equipment](https://github.com/EmpoweredHouse/appunite-equipment) `main` at `67e3e91` (its PR #5), `ghcr.io/empoweredhouse/appunite-equipment@sha256:80f2c8af…`, pinned to eh-os-contract `7e6b8c9` |
| The application on the local cluster | `ehos-ledger`'s image by digest (`Ehos.FirstDeployment.image/0`), deployed with its manifest raised to `ehos.manifest/v3` and `needs.people: read`, as `ledger/people` |

## Required to close the stage

From [TESTING.md, "What closes each stage"](../TESTING.md#what-closes-each-stage), row 11.

| Check | Result | Build | Notes |
| --- | --- | --- | --- |
| FM-20 for a workload's reading of the directory, refused at the next call | pass | `0c0e04d`, run 37848846828 | On the cluster: a credential taken while the agreement held is refused at its next `/api/people` call once a people manager withdraws, and the refusal is recorded with the workload as actor (`test/cluster/people_directory_test.exs`, "the workload reads the people only while a people manager agrees"). The same is shown through the endpoints in `test/ehos_web/workload_people_api_test.exs` (#274). Checked at each call, so the bound is the next call (D-81) |
| FM-21 for the people API's refusals | pass | `a6a0ea0` (PR #234), `8ae669f` (PR #275), `0c0e04d` | Each refusal of the people API is recorded, naming who, what and why: for people (`people_controller_test.exs`, #231) and for a workload (`workload_people_api_test.exs`, #274). On the cluster, the refusal before agreement and after withdrawal is counted in the audit record, as is each refusal at the other routes of `/api` (#299) |
| P-4 for the people API and the console | pass | `a6a0ea0` (PR #234) | The API's invite, rename, disable and enable go through the console's functions, so they keep its rules and its record, and an answer never carries a sign-in link (#231). Reading the people is decided by the same `ehos.people.read` on both surfaces (#229) |
| P-6 for `needs.people` across environments | pass | `8ae669f` (PR #275), `d2307d6` (PR #271) | Asking in `ehos.yaml` is not having: the workload is refused until a people manager agrees, on the cluster too (#299). The workload of another environment is refused ("is refused to the workload of another environment"). An environment removed and created again under the same name does not inherit the agreement ("is refused once the environment is removed", and `test/ehos/people/agreements_test.exs`, #266) |
| P-7 with D-81's one exception | pass, in two places | `0c0e04d`; appunite-equipment `67e3e91` | On the cluster, with the governance plane scaled to zero, EHOS answers 503 to the workload's token request and to its call, and ledger still decides at its own address (#299). The exception, a page that lists EHOS's people saying EHOS cannot be reached while the rest works, is appunite-equipment's: its tests run its pages with EHOS unreachable (`test/appunite_equipment_web/live/equipment_live_test.exs`, "a table says so when EHOS cannot name its people" and "says so when EHOS cannot answer, and keeps what was typed"). Stage 10 showed the rest of P-7 for the same application on the server (#233). ehos-ledger has no pages, so the exception is not shown on the cluster |

## The roadmap's "done when"

From [ROADMAP.md, Stage 11](../ROADMAP.md#stage-11--the-people-directory).

| Part | Result | Notes |
| --- | --- | --- |
| appunite-equipment, deployed through EHOS, offers EHOS's people in its forms after a people manager agreed, and stores their ids | pass, on the server | On Stage 10's server, appunite-equipment `67e3e91`, after the user agreed on the people page: its forms offered EHOS's people, as the user confirmed. The audit record has `people.agree` and the workload's `credential.issue` (#294). The contract keeps the person's EHOS id |
| … and is refused at the next call once the agreement is withdrawn | pass, on the cluster | Not done on the server: the withdrawal there is the user's (#294). Shown on the local cluster with ehos-ledger as the workload, in CI (#299) |
| With the governance plane stopped, its other pages and commands keep working and the list says EHOS cannot be reached | pass, by its tests and on the cluster | appunite-equipment's tests, as under P-7 above. On the cluster, ledger keeps deciding at its address while EHOS answers 503 (#299) |
| A person invited with no role sees only their own access in the console | pass | `test/ehos_web/navigation_test.exs` and the console's tests (#240, PR #243). On the cluster, a person bound only an application's role signs in with an invitation's link, finds no Environments or Resources in the navigation, and is sent away from `/environments`, `/environments/people` and `/resources` (#299) |

## Found by the stage and fixed in it

- Binding appunite-equipment's role on the server showed the bindings page's role and scope fields
  hard to use. The page now chooses a role from a list of what each grants, and offers only where
  it can be bound (#295, PR #296).
- That list could not be used from the keyboard. The design system now has the listbox, its look in
  its source in Claude Design and its components in `ehos_design` 0.2.0
  ([D-86](../adr/0086-the-design-system-s-source-holds-component-stylesheets-and-ehos-design-ships-the-components-built-on-them.md),
  EmpoweredHouse/ehos-tools#56). The console moves to it in PR #302.

## Left open

Under the milestone, each with why it waits:

- #235: the prefix search uses no index;
- #236: calls that fail authentication, and refusals, are not rate-limited, with the numbers the user's to choose;
- #242: `/api/deployments` tells environment names apart by status;
- #247: a manifest with a key given twice reads differently in EHOS and in other tools.

ehos-tools#55, the template's sections that name `ehos.yaml.v2.json` in an application on
`ehos.yaml/v3`, is ehos-tools'.

## Deviations

- **The closing test's application.** The roadmap names appunite-equipment. The test on the local
  cluster deploys ehos-ledger's image with a v3 manifest instead, and calls as its workload with the
  key the operator made. A test application that calls `/api/people` would have meant a new image,
  and the property under test is EHOS's side (#299).
- **The withdrawal on the server.** It is not done there yet; it is shown on the cluster (#294,
  #299).
- **The page that says EHOS cannot be reached** is shown by appunite-equipment's tests, not on the
  cluster or on the server with the governance plane stopped (#299).
- **eh-os-contract has no tag** for the people client, by the user's choice; appunite-equipment pins
  the commit (eh-os-contract#252).
