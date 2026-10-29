# Builds as records

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the step's issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything
this plan opens goes under the
[Builds as records milestone](https://github.com/EmpoweredHouse/eh-os/milestone/21).
The plan runs beside the stages, as the user decided on 26 October 2026. It builds
[D-146](../adr/0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md),
proposed in [#1008](https://github.com/EmpoweredHouse/eh-os/pull/1008) and accepted that day in
[#1011](https://github.com/EmpoweredHouse/eh-os/pull/1011), which brings this plan.

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The decision | ☑ | D-146 in [#1008](https://github.com/EmpoweredHouse/eh-os/pull/1008), accepted in [#1011](https://github.com/EmpoweredHouse/eh-os/pull/1011) |
| 1 · What a promotion changes, from the commits EHOS holds today | ☑ | [#1012](https://github.com/EmpoweredHouse/eh-os/issues/1012); [#1017](https://github.com/EmpoweredHouse/eh-os/pull/1017); follow-up [#1015](https://github.com/EmpoweredHouse/eh-os/issues/1015) |
| 2 · The bundle, and one command that writes it | ☑ | [#1014](https://github.com/EmpoweredHouse/eh-os/issues/1014); [#1020](https://github.com/EmpoweredHouse/eh-os/pull/1020), [eh-os-contract#459](https://github.com/EmpoweredHouse/eh-os-contract/pull/459); follow-up [#1019](https://github.com/EmpoweredHouse/eh-os/issues/1019) |
| 3 · A build, registered | ☑ | [#1032](https://github.com/EmpoweredHouse/eh-os/issues/1032); [#1034](https://github.com/EmpoweredHouse/eh-os/pull/1034), [#1035](https://github.com/EmpoweredHouse/eh-os/pull/1035); follow-up [#1033](https://github.com/EmpoweredHouse/eh-os/issues/1033) |
| 4 · A deployment names a build | ☑ | [#1037](https://github.com/EmpoweredHouse/eh-os/issues/1037); [#1043](https://github.com/EmpoweredHouse/eh-os/pull/1043); follow-ups [#1040](https://github.com/EmpoweredHouse/eh-os/issues/1040), [#1041](https://github.com/EmpoweredHouse/eh-os/issues/1041), [#1042](https://github.com/EmpoweredHouse/eh-os/issues/1042) |
| 5 · Builds in the console | ☑ | [#1045](https://github.com/EmpoweredHouse/eh-os/issues/1045); [#1047](https://github.com/EmpoweredHouse/eh-os/pull/1047), [#1049](https://github.com/EmpoweredHouse/eh-os/pull/1049) |
| 6 · `ehosctl` | ☑ | [#1051](https://github.com/EmpoweredHouse/eh-os/issues/1051), [ehos-tools#498](https://github.com/EmpoweredHouse/ehos-tools/issues/498); [ehos-tools#514](https://github.com/EmpoweredHouse/ehos-tools/pull/514) |
| 7 · The template registers and deploys builds | ☑ | [#1056](https://github.com/EmpoweredHouse/eh-os/issues/1056), [ehos-tools#554](https://github.com/EmpoweredHouse/ehos-tools/issues/554); [ehos-tools#569](https://github.com/EmpoweredHouse/ehos-tools/pull/569); follow-up [#1088](https://github.com/EmpoweredHouse/eh-os/issues/1088) |
| 8 · On a server: merged, built, tried and promoted | ☑ | [#1089](https://github.com/EmpoweredHouse/eh-os/issues/1089); [#1100](https://github.com/EmpoweredHouse/eh-os/pull/1100), [ehos-tools#601](https://github.com/EmpoweredHouse/ehos-tools/pull/601), [ehos-tools#603](https://github.com/EmpoweredHouse/ehos-tools/pull/603); releases [ehos-tools#602](https://github.com/EmpoweredHouse/ehos-tools/pull/602), [ehos-tools#604](https://github.com/EmpoweredHouse/ehos-tools/pull/604); follow-ups [#1092](https://github.com/EmpoweredHouse/eh-os/issues/1092), [#1094](https://github.com/EmpoweredHouse/eh-os/issues/1094), [ehos-tools#595](https://github.com/EmpoweredHouse/ehos-tools/issues/595) |

**Current:** the plan is done (29 October 2026). CI registers each build it publishes with the
commit GitHub's token names, a deployment names a build, and a promotion's review links to GitHub's
comparison with production and lists the pull requests between them. Released in EHOS 0.22.0 and
0.23.0, eh-os-contract v0.12.0 with `mix eh_os_contract.bundle`, `ehos_app` 0.22.0 and `ehosctl`
0.29.0. Step 8 showed it on a trial installation with EHOS 0.23.0
([#1089](https://github.com/EmpoweredHouse/eh-os/issues/1089)): two pull requests of a generated
application merged, `main`'s build registered by CI, deployed by its ref and promoted, with both
pull requests' titles in the review.

**Next:** none in this plan. Open under the
[milestone](https://github.com/EmpoweredHouse/eh-os/milestone/21): the user's choice in #1088, a
trust that cannot require `main` protected beside pull requests, and in #1092, confirming one's own
GitHub account on an installation of one person; #1094, where a people manager confirms an account;
and the reviews' follow-ups #1019, #1040, #1059 and #1060.

## Context

The console names a version by its image digest. Since D-129 a deployment made with a pipeline's
credential also shows the repository, ref, commit and run GitHub's token named, with the commit and
the run linked (`EhosWeb.SourceComponents`), and one a person made shows the commit and ref they
stated. A candidate a person deployed without `--commit` shows the digest alone, as one did on 26
October 2026, and a promotion's review says nothing of what it changes. What `main` builds is
unknown to EHOS until someone deploys it by hand, pairing an image and a manifest from the
`ehos-deployment` artifact.

What is there to build on:

- `Ehos.Deployments.Source`, a deployment's `source` (D-129): `github_run`, from the exchange found
  by the credential's `jti`, or `stated`, its form checked, never its truth. Its form checks are the
  ones a build's stated fields extend.
- `Ehos.DeploymentIdentities.Exchange`, which verifies GitHub's token and records repository, ref,
  commit, event, workflow, run and attempt for each exchange (D-110, D-121).
- `Ehos.Deployments.deploy`, which decides a deployment from an image, a manifest and graph
  documents in one transaction, and `DeploymentController.create`, `POST /api/v1/deployments`.
- `Ehos.Landscape`, which keeps a deployment's graph documents once per application (D-123, D-134).
- `Ehos.Promotions.review/3` and `PromotionsLive`, the review that shows a candidate's source.
- `Ehos.Environments.Expirer`, the governance plane's own periodic decision, the pattern for removing
  unused builds.
- In eh-os-contract, `mix eh_os_contract.manifest` (`eh_os_contract_auth`) and
  `mix eh_os_contract.graph` (`eh_os_contract`); in ehos-tools, `ehosctl verify`, `ehosctl deploy`
  and the template's `ci.yml` with its `check`, `image`, `publish` and `preview` jobs.

## Steps

### 1 · What a promotion changes, from the commits EHOS holds today

eh-os. Depends on nothing.

- A promotion's review shows a link to GitHub's comparison, `/compare/<in force>...<candidate>`,
  when the version in force in production and the candidate both have a `github_run` source of the
  same repository; otherwise it says which of the two names no commit GitHub's token gave. Built
  from those two sources alone, never from a stated field, each path segment encoded.
- It is part of production's side of the review: shown only when `in_force` is (to whoever is
  `there`). `in_force_digest` names a manifest version, which deployments of several images share,
  so a promotion keeps `in_force_deployment_id`, the deployment active in production when it is
  asked for (a migration; nil for one asked for before), and the review compares with it, or with the
  deployment active now while none is kept. A decided one never compares the candidate with itself.
- A source keeps a repository's name, not its id, so this step compares names; step 3 keeps the id,
  and the comparison moves to it then.
- The API's review gives the same as `compare`, inside production's side; `docs/promotions-api.md`
  says so.
- A line in `CHANGELOG.md`.
- Done when:
  - the link appears for two `github_run` sources of one repository;
  - it does not appear when either is `stated` or missing, or when the repositories differ, and the
    review says why;
  - a reader who does not see production's side gets neither the link nor the reason;
  - a decided promotion compares with the deployment active in production when it was asked for,
    not the one active after it;
  - D-105's tests are unchanged.

### 2 · The bundle, and one command that writes it

eh-os for the bundle's schema, eh-os-contract for the command. Depends on nothing in eh-os's code.

- `priv/schemas/ehos.bundle/v1.json` in eh-os: `bundle.json` names the bundle's format version and
  each file, the manifest and each graph document, by path and SHA-256, within D-123's bounds (at
  most 512 graph documents, 32 MiB in all). `docs/bundle.md` says what a bundle is and who reads
  it.
- `mix eh_os_contract.bundle --output-dir <dir>` in `eh_os_contract_auth`, which writes the manifest,
  the graph documents and `bundle.json`, refusing a directory that holds anything, as
  `eh_os_contract.graph` does. `eh_os_contract.manifest` and `eh_os_contract.graph` stay, and their
  documentation names the new command
  ([eh-os-contract](https://github.com/EmpoweredHouse/eh-os-contract), an issue there).
- eh-os-contract carries the bundle's schema as it carries `ehos.yaml`'s (D-111).
- Done when the command writes the files the schema names, each with its digest, for a project with
  contracts and one without, and a bundle eh-os's schema refuses is refused by the command too.

### 3 · A build, registered

eh-os. Depends on step 2 for the bundle's form.

- An `application_builds` table and `Ehos.Builds`:
  - the bundle: image digest, manifest bytes and digest, `bundle.json`'s digest, and graph documents
    kept once per application in `Ehos.Landscape`'s table, linked to the build by a table of their
    own, since `Ehos.Landscape.keep/2` links them to a deployment today;
  - the token's fields, from the exchange found by the credential's `jti`, as
    `Ehos.Deployments.Source` finds them, never from the request, with the repository's id and the
    workflow (`job_workflow_ref`) added, which `Source.run/1` does not carry today;
  - the stated fields of D-146, each with its form: commits, refs and numbers in ASCII as
    `Ehos.Deployments.Source` checks them; titles and author names normalised to NFC, at most 256
    characters, refused with a `Cc` character or a bidirectional control (U+202A to U+202E, U+2066 to
    U+2069), a joiner taken; a commit time in RFC 3339, UTC, not after registration; a pull request's number, head
    commit and title; at most 100 earlier commits, each a full commit and a title;
  - when it was registered and by which principal.
- `POST /api/v1/applications/:name/builds`, taken by a person holding `ehos.application.deploy` and
  by a pipeline's credential from any ref its trust accepts: the POST alone joins the routes of
  `:deployment_identity_api`, and it checks `ehos.application.deploy` at the application, the clause
  of `Ehos.Authority.identity_reaches?/3` that already admits a pipeline making an environment, with
  no D-121 pin, since registering reaches no environment; no new clause. `GET` lists an application's builds by ref, newest first, for people.
- One build per run attempt: a unique index on the application, the repository's id, the run and the
  attempt, and an insert that on conflict returns the build there when the image's and
  `bundle.json`'s digests match, and refuses otherwise.
- At most 60 registrations a minute per application on each node; past them 429, counted rather than recorded, as
  `Ehos.DeploymentIdentities.Exchange` counts. Each other registration, allowed or refused, is
  `build.register` in the audit record.
- `docs/builds-api.md`, the routes' rows in `docs/ehosctl.md`, an issue in ehos-tools for step 6, and
  a line in `CHANGELOG.md`.
- `Ehos.Builds.Expirer`, as `Ehos.Environments.Expirer`: a build no deployment names is removed 30
  days after it was registered, or as its ref's 51st unused build, oldest of that ref first; its graph
  documents with it unless something else keeps them, a deletion path `Ehos.Landscape` does not have
  today. Each pass is bounded, takes the build's row lock and checks again that nothing names it,
  and is recorded as `build.expire`. Indexes on `registered_at` and on the graph links back it.
- `docs/architecture/operation/` gets the build, with the `ehos-dev:architecture` skill: a concept
  page, or a section of `deployment-lifecycle.md`, as the skill decides, and the badges with it.
- Done when:
  - D-146's Confirmation's cases on a build's fields, on one build per run attempt (two at once
    included), on the route and its rate, and on a stated field's form pass;
  - a pull request's credential that registers a build still deploys only to its own environment;
  - an unused build expires after 30 days and as its ref's 51st, and a pull request's pushes remove
    no other ref's builds. That a used one is kept is step 4's.

### 4 · A deployment names a build

eh-os. Depends on step 3.

- `POST /api/v1/deployments?environment=E&application=A&build=…`, with no body, takes `build` in
  place of the image, the manifest and the graph documents: a build's id, looked up within the
  application named; a commit; or `latest` with a `ref`. A commit and `latest` resolve
  server-side, so `ehosctl` and the console mean the same, within one repository (`repository=`,
  needed when the builds that match come from more than one) to the build whose commit or ref
  GitHub's token named with the highest run and then attempt; a build stated by a person is
  deployed by id alone. A body, an `image`, or a stated `commit` or `ref` beside `build` is refused.
- The deployment is decided by the same `Ehos.Deployments.deploy`, from the build's image and
  manifest, keeps `build_id` (indexed, its foreign key restricting a delete), links the build's
  graph documents, and its name is its build's: `github_run` from the build's token fields, or
  `stated` as its registrant stated it.
- The runtime role may lock no row of `application_builds`, so the deployment takes the build's
  advisory lock, `build:<id>`, as the expirer does, but blocking, first in its decision's
  transaction and before `Ehos.Landscape` takes the documents' lock: otherwise it could deadlock
  with an expiry that removes the build and then takes that lock (#1032). It reads the build again
  under the lock, and one removed meanwhile is refused as not found.
- The expirer's due queries (`due/2`, `beyond_newest/2`, `due?/2`) leave out, and count without,
  every build a deployment names, so named old builds neither fill a page nor keep an unused one.
- A promotion and a rotation keep their deployment's build, so production's deployment shows it,
  as D-129's name is kept today.
- `docs/deployments-api.md`, the route's row in `docs/ehosctl.md`, the build in
  `docs/architecture/operation/`, a comment on EmpoweredHouse/ehos-tools#498 with the request's
  form, and a line in `CHANGELOG.md`.
- Done when:
  - a deployment by `build` is decided as one from the same files, refused where that one would be,
    keeps its build, and a promotion of it carries the build to production;
  - another application's build id is not found, and the refusal is recorded;
  - a commit or `latest` never resolves to a stated build, even one whose stated ref matches, nor to
    another repository's, and an old run run again does not pass a newer one;
  - a build a deployment names is not expired, and deploying a build being expired either keeps it
    or is refused, shown by a test that runs as the runtime role, as `expirer_test.exs` has two.

### 5 · Builds in the console

eh-os. Depends on steps 1, 3 and 4. Two pull requests under one issue.

- **5a, the builds.** The application's page gets a Builds tab, `?tab=builds`, for whoever may
  read its builds (`Ehos.Builds.list/3`): newest first, filtered by a ref GitHub's token named; each
  build's commit title, author and commit time as stated, when registered and by whom, its ref or
  pull request, and links to the commit and the run built from the token's fields alone. Beside
  each, for someone holding `ehos.application.deploy` in one of the application's ephemeral
  environments, "Deploy to an ephemeral environment", which asks which and deploys it by id
  (`Ehos.Deployments.deploy_build/5`), the deployment's tab then linked.
- **5b, a build wherever a version is listed** (candidates, a promotion's review, "In force",
  "Before"): a deployment from a build shows its build under D-129's labels, "From GitHub's token"
  for the run and the commit, "Stated by the run" (or by the person) for its title, author and
  time, the digest beside it; one from files as today. The deployments' history and the
  promotions' overview preload the build, without its manifest.
- **5b, what a promotion changes.** When step 1's link is made and the commit production runs is
  the candidate build's own or among the commits it stated, the review lists the candidate's
  commit and those before it down to production's, titled, as stated by the run, under the link and
  within production's side of the review. The API gives them as `changes`, null otherwise.
- `docs/DESIGN.md`'s rules; the console's action's row in `docs/ehosctl.md`; a line in
  `CHANGELOG.md` with each pull request.
- Done when:
  - each of those places shows a build-made deployment's build, and a files-made one as today;
  - the Builds tab lists and filters builds, and deploys one to an ephemeral environment, offered
    only where the person may deploy;
  - the review's list appears only when production's commit is in the build's list, and only to
    whoever sees production's side;
  - no link is made from a stated field, and a stated title with another script, or a format
    character, is shown under "stated by" as text.

### 6 · `ehosctl`

ehos-tools. Depends on steps 2, 3 and 4.

- `ehosctl builds register <dir> --image <ref@digest>`, which reads the bundle and, in a GitHub
  Actions job, the checkout: the commit's title, author and time, a pull request's number, head
  and title, and up to 100 earlier commits along first parents. It strips what EHOS refuses in a title
  or name and shortens what is past 256 characters, on a character's boundary, so a commit's title
  never fails a pipeline.
- `ehosctl builds list <app> [--ref <ref>]`.
- `ehosctl deploy --build <id | commit>`, `--build latest --ref <ref>`, each with `--repository`
  where the application trusts more than one, and `--bundle <dir>` in place
  of `--manifest` and `--graph`.
- `ehosctl verify` writes the bundle with `mix eh_os_contract.bundle`.
- Whether these need ehos-tools' own record (`T-xx`) is decided there.
- Done when each command is tested against EHOS's API as the console's action is (P-4), and
  `builds register` outside a GitHub Actions job sends no stated field it did not read from the
  checkout.

### 7 · The template registers and deploys builds

ehos-tools, `ehos_app`. Depends on step 6.

- `check` writes the bundle; `publish` registers the build after the index is pushed, on a push to
  `main` and on a pull request, with `id-token: write` and a checkout deep enough for the 100
  commits `ehosctl builds register` reads before the commit: `fetch-depth: 101` on a push, 102 on a
  pull request, whose test merge is one commit above its head (ehos-tools#498); `preview` deploys
  the build its own run registered, by id.
- A repository whose trust does not accept `refs/heads/main` keeps today's behaviour there, and
  `publish` says how to add the ref, with the trust requiring a protected ref (D-146,
  Consequences). The workflow's comment says that another flow changes its `push` branches and the
  trust's refs alike.
- `ehos_app`'s workflow fixtures and its install test move with it.
- Done when a generated project's CI registers a build on `main` and on a pull request, and its
  preview is made from its build.

### 8 · On a server: merged, built, tried and promoted

eh-os, ehos-tools, on a trial installation, then CI's Cluster job where it reaches.

- First a build of `main` deployed and promoted, so production's commit is one `main`'s history
  holds: a pull request's candidate has a test-merge commit no branch holds (D-146).
- Then two pull requests of a generated application merged; `main`'s build registered by CI;
  deployed with `ehosctl deploy --build latest --ref refs/heads/main` to an ephemeral environment;
  promoted; the review shows the comparison link and both pull requests' titles.
- A person's build registered with `ehosctl builds register` shows as stated by them.
- What was seen goes on the step's issue. D-146's concepts in `docs/architecture/maturity.yml` then
  name the pull requests, and the interim notes on the promotion and deployment pages go.
- Done when that runs on the server, and EHOS, `ehosctl`, `ehos_app` and `eh_os_contract` are
  released with it (`docs/releases.md`).

## Not in this plan

- Whether production accepts only a candidate made from a build: a record of its own once builds
  exist (D-146).
- A build provenance attestation (D-146's option 4), when a maintained library lets EHOS verify one.
- A credential that may only register builds, narrower than a branch's D-110 reach (D-146,
  Consequences).
- Removing `eh_os_contract.manifest` and `eh_os_contract.graph`, and deploying from files: once every
  client sends bundles.
