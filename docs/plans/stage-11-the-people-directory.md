# Stage 11 · The people directory

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests; the reasons, decisions
and evidence go on the issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything the
stage opens is under the [Stage 11 milestone](https://github.com/EmpoweredHouse/eh-os/milestone/3);
a step's issue is opened when the step starts.

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · This plan, the stage in ROADMAP.md and TESTING.md | ☑ merged on 8 October 2026 (`7110e46`) | PR #228; D-80 to D-82 accepted and merged in PR #227 (`c6755dc`) |
| 1 · A person's name, `ehos.people.read` and its role (D-80) | ☑ merged on 8 October 2026 (`56cc449`) | [#229](https://github.com/EmpoweredHouse/eh-os/issues/229); PR #230 |
| 2 · The people API (D-80) | ☑ merged on 8 October 2026 (`a6a0ea0`) | [#231](https://github.com/EmpoweredHouse/eh-os/issues/231); PR #234; follow-ups #235, #236 |
| 3 · Sign-in's `email` and `profile` scopes (D-80) | ☑ merged on 8 October 2026 (`fbbbf0e`) | [#238](https://github.com/EmpoweredHouse/eh-os/issues/238); PR #239 |
| 4 · The console for people without a platform capability (D-82) | ☑ merged on 8 October 2026 (`60eb541`) | [#240](https://github.com/EmpoweredHouse/eh-os/issues/240); PR #243; follow-up #242 |
| 5 · `needs.people` in `ehos.yaml/v3` and the manifest (D-81) | ☑ merged on 8 October 2026 (`d2cdef4`) | [#244](https://github.com/EmpoweredHouse/eh-os/issues/244); PR #263; follow-up #247 |
| 6 · The workload principal and the people manager's agreement (D-81) | ☑ merged on 8 October 2026 (`d2307d6`) | [#266](https://github.com/EmpoweredHouse/eh-os/issues/266); PR #271 |
| 7 · `client_credentials` and a workload at `/api/people` (D-81) | ☑ merged on 8 October 2026 (`8ae669f`) | [#274](https://github.com/EmpoweredHouse/eh-os/issues/274); PR #275 |
| 8 · The people client in `eh_os_contract_auth` (D-81, eh-os-contract) | ☑ merged on 8 October 2026 (eh-os-contract `7e6b8c9`), no tag: pinned by SHA (the user's choice) | [eh-os-contract#252](https://github.com/EmpoweredHouse/eh-os-contract/issues/252); eh-os-contract PR #253 |
| 9 · appunite-equipment chooses an employee from EHOS | ☑ on Stage 10's server on 8 October 2026 (appunite-equipment `67e3e91`) | [#294](https://github.com/EmpoweredHouse/eh-os/issues/294); appunite-equipment PR #5 |
| 9b · Binding a role from a list of what it grants (#295, found in step 9) | ☑ merged on 8 October 2026 (`c0e0c34`) | [#295](https://github.com/EmpoweredHouse/eh-os/issues/295); PR #296 |
| 10 · The closing test | ☑ merged on 8 October 2026 (`0c0e04d`) | [#299](https://github.com/EmpoweredHouse/eh-os/issues/299); PR #300 |
| 11 · Close the stage | ☑ merged on 8 October 2026 (`fad2958`); released as EHOS 0.4.0 on 9 October 2026 (`v0.4.0` on `815e091`) | PR #303, [the evidence record](../evidence/stage-11.md); the release, PR #304 |

**Current:** the stage is closed ([evidence](../evidence/stage-11.md)) and released as EHOS
0.4.0, which runs on Stage 10's server since 9 October 2026 (`sha256:0ebea5db…`). The role picker
is `ehos_design` 0.2.0's (D-86, PR #302), in 0.4.0 and on the server. Open under the milestone:
the follow-ups, issues #235, #236, #242 and #247.

**Next, the user's:** withdraw the agreement on the server and see appunite-equipment's form say so
(the evidence record's one deviation still open there), and test appunite-equipment's move to the
design system's combobox, its draft PR #6. Neither changes this stage's code.

## Context

appunite-equipment's forms name an employee as free text, so nothing ties a computer to the person
who signs in. EHOS holds the company's people, but nothing outside the console can read them, and
sign-in tells an application nothing but `sub`. Three records, accepted by the user on 8 October
2026, decide the way:

- [D-80](../adr/0080-ehos-s-api-lists-people-to-ehos-people-read-and-manages-them-for-ehos-people-manage.md):
  a person has a `name`; `ehos.people.read` and the role `ehos.people_reader`; `/api/people` lists
  and reads people, and a manager invites, renames, disables and enables them there; sign-in offers
  `email` and `profile`.
- [D-81](../adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md):
  an application asks for `needs.people: read`, a people manager agrees, and its workload, a
  principal of its own, reads `GET /api/people` with a `client_credentials` credential, decided at
  each call, keeping no copy.
- [D-82](../adr/0082-only-the-people-who-deploy-and-run-the-platform-see-its-environments-and-resources.md):
  only holders of a platform capability see Environments and Resources; everyone sees their roles
  with links to their applications, their credentials, the `ehos.yaml` check and their own
  activity.

Who is a person in EHOS was answered for this on
[#100](https://github.com/EmpoweredHouse/eh-os/issues/100): whoever signs in to any application.

**Why it is numbered 11, and what it needs.** It needs Stage 9's provider and client keys, which
are on `main` (Stage 9's steps 2 to 4), not Stage 9's close. Step 9 deploys appunite-equipment, on
the local cluster first and then on Stage 10's server once Stage 10 has closed.

## Work in other repositories

- **`eh-os-contract`**: the people client in `eh_os_contract_auth` (step 8).
- **`ehos-tools`**: the template's `ehos.yaml` writes `schema: ehos.yaml/v2` today; nothing changes
  unless an application asks for people. `ehosctl`'s `ehos.yaml` check follows EHOS's published
  schemas, so it learns v3 from step 5 without code.
- **`appunite-equipment`**: the employee chosen from EHOS (step 9).

## The steps

Each is a few lines until it starts; its issue then holds the detail.

### 0 · This plan, the stage in ROADMAP.md and TESTING.md

This file, Stage 11 in `docs/ROADMAP.md`, its row in `docs/TESTING.md` ("What closes each stage"),
and the milestone.

### 1 · A person's name, `ehos.people.read` and its role (D-80)

- `people.name`, nullable, D-75's rule; set at invitation and on the people page by a manager, and
  by the person in their settings, each change recorded.
- `ehos.people.read` in `Ehos.Authority`'s catalogue, `ehos.people.manage` implying it in
  `allowed?/3`, the role `ehos.people_reader`; the bindings page offers it only at the platform.
- The people page opens to a reader, without actions.

### 2 · The people API (D-80)

- `GET /api/people` (`state`, `q`, `limit`, `after` as keyset over `(email, id)`, `Link`),
  `GET /api/people/:id`, `POST /api/people`, `PATCH /api/people/:id` (`name` only),
  `POST /api/people/:id/disable` and `…/enable`, through the console's functions.
- The capability checked before the id is looked up; refusals and writes recorded, allowed reads
  not; `POST` answers `mailed` or `delivery: none`, never a link.
- A rate limit per principal. The library is chosen in the step and said on its issue (Hammer is
  the first candidate); a decision record only if it becomes part of the security model beyond
  this route.

### 3 · Sign-in's `email` and `profile` scopes (D-80)

- Discovery, the authorization request and the refresh carry the granted scopes; the ID token and
  userinfo give `email`, `email_verified` and `name` per scope; the credential for an application
  carries `scope`, nothing else of identity.
- Userinfo refuses a credential whose audience is not the client's own application.
- The conformance gate's expected warnings and skipped modules updated (D-66), and its run green.

### 4 · The console for people without a platform capability (D-82)

- One query in `Ehos.Authority` for "any of the platform capabilities, anywhere", and
  `EhosWeb.Authorize` taking it; Environments and Resources behind it, the navigation following.
- My roles links each application environment that serves pages to its address.
- My activity: a page over `audit_events` by actor (the person and their agents), newest first,
  paged, on a new index `(actor_id, occurred_at)`; a test that keeps the catalogue and the list of
  platform capabilities in step.

### 5 · `needs.people` in `ehos.yaml/v3` and the manifest (D-81)

- `priv/schemas/ehos.yaml/v3.json`, the conversion from v1 and v2, `docs/ehos-yaml.md`; a new
  `ehos.manifest` version whose `ehos_yaml` may be v3, and `docs/manifest.md`.
- The deployment carries the need to the operator, which gives the workload its client key when it
  asks for people even without `sign_in` (D-69 extended); `EHOS_ISSUER` is already given (D-56).

### 6 · The workload principal and the people manager's agreement (D-81)

- `principals.kind` gains `workload`, one per application × environment by their ids, created
  with the first deployment that asks for people; binding a role to one refused; its audit label.
- The agreement, keyed by ids: agreed and withdrawn on the people page by a holder of
  `ehos.people.manage` at the platform, shown on the application's environment tab, each a
  recorded decision; effective only while the deployment in force asks.

### 7 · `client_credentials` and a workload at `/api/people` (D-81)

- `Ehos.SignIn.Token` accepts `client_credentials` from a client that asks for people, with
  `private_key_jwt`, `resource` EHOS's issuer or none, no `scope`, no refresh or ID token; the code
  and refresh grants require `sign_in` and never accept EHOS's address.
- `APIAuth` gives a workload a scope of its own; `GET /api/people[/:id]` admits it while its
  agreement is in force, every other route refuses it; a rate limit per client at the token
  endpoint.
- The client a `client_credentials` request names is looked up as sign-in's are, on one row: the
  application's active deployment there, its environment not removed, its key reported, and its
  own spec asking `people: read`. The poller copies a reported key to every in-force row, so a
  key alone never says the deployment still asks (found by step 5's review).

### 8 · The people client in `eh_os_contract_auth` (D-81, eh-os-contract)

- Takes and renews the workload's credential, lists and reads people by id, maps EHOS's refusals
  and unavailability to errors an application shows; exposes `sub` as a person's key at sign-in.
- The manifest generator (`mix eh_os_contract.manifest`) reads `ehos.yaml/v3` and writes an
  `ehos.manifest/v3` for it; `docs/ehos-yaml.md`'s example then moves to v3.
- Released with a tag, so applications pin it. Not done, by the user's choice (8 October 2026):
  a tag releases the whole repository, the engine's unreleased work included; applications pin
  the merge commit instead.

### 9 · appunite-equipment chooses an employee from EHOS

- Who sees the list is decided by the application's own roles, not by an EHOS capability of the
  person (the user's choice, 8 October 2026): the list is fetched only for a page whose command
  the signed-in person's role allows, so someone without the role is refused by the application
  before EHOS is asked, and gets no data. EHOS decides only whether the application may read at
  all (D-81's agreement).
- `needs.people: read` in its `ehos.yaml`; the forms that name an employee or a buyer offer people
  from EHOS with a prefix search, store the person's id, show name and email; a page that cannot
  reach EHOS says so and keeps what was entered.
- The names already stored as text are not carried over: the user chose on 8 October 2026 to
  empty appunite-equipment's database and start afresh once the picker is deployed. Emptying the
  database on ehos-trial is confirmed with the user at that moment, since it cannot be undone.
- Deployed on the local cluster, then on Stage 10's server, where the administrator (the user)
  gives the agreement on the people page; a role holding `ehos.people.manage` alone waits until a
  client has someone who manages people without running the platform.

### 9b · Binding a role from a list of what it grants (#295)

Found binding `appunite-equipment.equipment_manager` on the server in step 9. The bindings page
picks the role from a list grouped as the platform's and each application's, each row its title and
what it grants, and offers only the scopes the chosen role can be bound in; one is chosen at once.
`Ehos.RoleBindings.bind/4` still decides and records.

### 10 · The closing test

On the local cluster, in CI's Cluster job (`test/cluster/people_directory_test.exs`): ehos-ledger,
deployed through EHOS with an `ehos.manifest/v3` that asks for the people, takes a credential as
its workload with the key the operator made, and is refused at `/api/people` until a people manager
agrees; it lists people; a withdrawal refuses its next call; its credential is refused at every
other route of `/api`; with the governance plane stopped, EHOS answers 503 and ledger keeps
deciding at its address; a person bound only an application's role signs in and sees no
Environments or Resources. The page that says EHOS cannot be reached is step 9's (#299 says why).

### 11 · Close the stage

The evidence record from the milestone's closing comments, the roadmap's status line, the
milestone closed.

## Not in this stage

- Filtering the directory by role or application (D-80's consequence), until an installation with
  outside people has an application that reads it.
- `given_name` and `family_name`.
- A cache of the directory in an application (D-81's revisit condition).
- Narrowing the infrastructure pages to the holder's applications (D-82).
- The rest of #100: self-registration, branding of the sign-in pages, scale, GDPR.

## Risks

- **The provider grows a third grant type.** The separation of grant types per client (step 7) is
  where a mistake hands a page a person's EHOS credential; its tests come before its code.
- **Step 4 changes pages tests assume open.** The navigation tests and the Stage 5 and 9 cluster
  tests that visit Environments as an ordinary person have to bind a platform capability first.
- **appunite-equipment's page depends on EHOS.** Accepted in D-81; step 9 shows the failure in
  words, and step 10 proves the rest of the application unaffected.
