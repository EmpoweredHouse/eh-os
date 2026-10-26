# Builds as records

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the step's issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything
this plan opens goes under the
[Builds as records milestone](https://github.com/EmpoweredHouse/eh-os/milestone/21).
The plan runs beside the stages, as the user decided on 26 October 2026. It builds
[D-146](../adr/0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md),
proposed in [#1008](https://github.com/EmpoweredHouse/eh-os/pull/1008) and accepted that day in the
pull request that brings this plan.

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The decision | ☑ | D-146 in [#1008](https://github.com/EmpoweredHouse/eh-os/pull/1008), accepted with this plan |
| 1 · What a promotion changes, from the commits EHOS holds today | ☐ | |
| 2 · The bundle, and one command that writes it | ☐ | |
| 3 · A build, registered | ☐ | |
| 4 · A deployment names a build | ☐ | |
| 5 · Builds in the console | ☐ | |
| 6 · `ehosctl` | ☐ | |
| 7 · The template registers and deploys builds | ☐ | |
| 8 · On a server: merged, built, tried and promoted | ☐ | |

**Current:** nothing started.

**Next:** step 1, which needs nothing else, and step 2, which needs nothing in eh-os's code; each may
run in a session of its own.

## Context

The console names a version by its image digest. Since D-129 a deployment made with a pipeline's
credential also shows the repository, ref, commit and run GitHub's token named, with the commit and
the run linked (`EhosWeb.SourceComponents`), and one a person made shows the commit and ref they
stated. A candidate a person deployed without `--commit` shows the digest alone, as taxvision's did
on 26 October 2026, and a promotion's review says nothing of what it changes. What `main` builds is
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
  from those two sources alone, never from a stated field.
- The API's review gives the same as `compare`, next to the candidate's `source`;
  `docs/promotions-api.md` says so.
- A line in `CHANGELOG.md`.
- Done when:
  - the link appears for two `github_run` sources of one repository;
  - it does not appear when either is `stated` or missing, or when the repositories differ, and the
    review says why;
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
  - the bundle: image digest, manifest bytes and digest, graph documents kept through
    `Ehos.Landscape` once per application;
  - the token's fields, from the exchange found by the credential's `jti`, as
    `Ehos.Deployments.Source` finds them, never from the request;
  - the stated fields of D-146, each with a bounded form, extending `Ehos.Deployments.Source`'s
    checks: title, author name, commit time; a pull request's number, head commit and title; at most
    100 earlier commits, each a full commit and a title;
  - when it was registered and by which principal.
- `POST /api/v1/applications/:name/builds`, taken by a pipeline's credential from any ref its trust
  accepts, and by a person holding `ehos.application.deploy`; `GET` lists an application's builds by
  ref, newest first. One build per run attempt: the same attempt gets its build back, a different
  bundle from it is refused. Each registration, allowed or refused, is `build.register` in the
  audit record. `docs/builds-api.md`, the routes' rows in `docs/ehosctl.md`, and an issue in
  ehos-tools for step 6.
- `Ehos.Builds.Expirer`, as `Ehos.Environments.Expirer`: a build no deployment names is removed 30
  days after it was registered, its graph documents with it unless something else keeps them,
  recorded as `build.expire`.
- `docs/architecture/operation/` gets the build, with the `ehos-dev:architecture` skill: a concept
  page, or a section of `deployment-lifecycle.md`, as the skill decides, and the badges with it.
- Done when D-146's Confirmation's first three cases and the expiry pass, and a pull request's
  credential that registers a build still deploys only to its own environment.

### 4 · A deployment names a build

eh-os. Depends on step 3.

- `POST /api/v1/deployments` takes `build`, a build's id, in place of the image, the manifest and
  the graph documents. The deployment is decided by the same `Ehos.Deployments.deploy`, keeps
  `build_id`, and its name is its build's. `latest` with a `ref` resolves to the newest build from
  that ref, server-side, so `ehosctl` and the console mean the same.
- A promotion keeps its candidate's build, so production's deployment shows it, as D-129's name is
  kept today.
- `docs/deployments-api.md` and the route's row in `docs/ehosctl.md`. A line in `CHANGELOG.md`.
- Done when a deployment by `build` is decided as one from the same files, refused where that one
  would be, keeps its build, and a promotion of it carries the build to production.

### 5 · Builds in the console

eh-os. Depends on steps 3 and 4.

- The application's page lists its builds by ref: commit title, author, commit time, when
  registered, ref or pull request, links to the commit and the run built from the token's fields;
  "Deploy to an ephemeral environment" for someone holding `ehos.application.deploy`, asking which.
- Wherever a version is listed (candidates, promotions, a promotion's review, "In force", "Before"),
  a deployment from a build shows its build under D-129's labels, "stated by the run" for the run's
  fields, the digest beside it.
- A promotion's review shows the commits between production's and the candidate's when the version
  in force's commit is among those the candidate's build stated, as stated by the run, under step
  1's link. The API gives them as `changes`.
- `docs/DESIGN.md`'s rules; a line in `CHANGELOG.md`.
- Done when each of those places shows a build-made deployment's build, a files-made one as today,
  and the review's list appears only when the in-force commit is in the build's list.

### 6 · `ehosctl`

ehos-tools. Depends on steps 2, 3 and 4.

- `ehosctl builds register <dir> --image <ref@digest>`, which reads the bundle and, in a GitHub
  Actions job, the checkout: the commit's title, author and time, a pull request's number, head
  and title, and up to 100 earlier commits along first parents.
- `ehosctl builds list <app> [--ref <ref>]`.
- `ehosctl deploy --build <id | commit>`, `--build latest --ref <ref>`, and `--bundle <dir>` in place
  of `--manifest` and `--graph`.
- `ehosctl verify` writes the bundle with `mix eh_os_contract.bundle`.
- Whether these need ehos-tools' own record (`T-xx`) is decided there.
- Done when each command is tested against EHOS's API as the console's action is (P-4), and
  `builds register` outside a GitHub Actions job sends no stated field it did not read from the
  checkout.

### 7 · The template registers and deploys builds

ehos-tools, `ehos_app`. Depends on step 6.

- `check` writes the bundle; `publish` registers the build after the index is pushed, on a push to
  `main` and on a pull request, with `id-token: write` and `fetch-depth: 101`; `preview` deploys the
  build its own run registered, by id.
- A repository whose trust does not accept `refs/heads/main` keeps today's behaviour there, and
  `publish` says how to add the ref, with the trust requiring a protected ref (D-146,
  Consequences). The workflow's comment says that another flow changes its `push` branches and the
  trust's refs alike.
- `ehos_app`'s workflow fixtures and its install test move with it.
- Done when a generated project's CI registers a build on `main` and on a pull request, and its
  preview is made from its build.

### 8 · On a server: merged, built, tried and promoted

eh-os, ehos-tools, on a trial installation, then CI's Cluster job where it reaches.

- Two pull requests of a generated application merged; `main`'s build registered by CI; deployed
  with `ehosctl deploy --build latest --ref refs/heads/main` to an ephemeral environment; promoted;
  the review shows the comparison link and both pull requests' titles.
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
