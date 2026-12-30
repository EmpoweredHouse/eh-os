# Releases

How EHOS and the components around it are versioned, how a release is made, and what each release
says about itself, as
[D-91](adr/0091-every-component-releases-the-same-way-and-says-which-interfaces-it-produces-and-accepts.md)
decided. The same rules hold in eh-os, ehos-tools and ehos_contract; this page is where they are
written down, and the other two repositories link here.

## Components and their tags

A tag names what is released together. The maintainer decides when to release: they start the
release workflow and merge the pull request that it opens. The workflow makes the tag, and CI does
everything after it.

| Component | Repository | Tag | Changelog | Marked latest on GitHub |
| --- | --- | --- | --- | --- |
| `ehos` | eh-os | `vX.Y.Z` | `CHANGELOG.md` | yes |
| `ehosctl` | ehos-tools | `vX.Y.Z`, as mise resolves it | `packages/ehosctl/CHANGELOG.md` | yes |
| `ehos_app` | ehos-tools | `ehos_app-vX.Y.Z` | `packages/ehos_app/CHANGELOG.md` | no |
| `ehos_design` | ehos-tools | `ehos_design-vX.Y.Z` | `packages/ehos_design/CHANGELOG.md` | no |
| `ehos_platform` | ehos-tools | `ehos_platform-vX.Y.Z` | `packages/ehos_platform/CHANGELOG.md` | no |
| The `ehos-dev` and `ehos-app` Claude Code plugins | ehos-tools | `ehos-dev-vX.Y.Z`, `ehos-app-vX.Y.Z`, with no GitHub release | none: each plugin's version is in its `plugin.json`, raised in the pull request that changes it, the exception to the rules below; its tag is never moved, since a project's marketplace `ref` names it | — |
| `ehos_contract` and its packages | ehos_contract | `vX.Y.Z`, following the engine's version; each package keeps its own | each package's `CHANGELOG.md` | yes |
| The `ehos-contract` Claude Code plugin | ehos_contract | `ehos-contract-plugin-vX.Y.Z`, with no GitHub release | none: its version is in its `plugin.json`, as for the plugins of ehos-tools | — |

ehos_contract's packages are released together, from one commit, but each keeps its own version:
an application required `eh_os_contract_auth` `~> 0.1.0` while the engine was at 0.3.0, and one
shared number would break it. At a release, each package with fragments moves to its own next
version, and the tag follows the engine's. So every release moves the engine: one
that releases another package alone gives the engine a patch whose section says so, and a version
already released at an earlier tag is not released again.

Until v0.16.0 the component was `eh_os_contract`, in the repository eh-os-contract. The
`release.json` of each earlier release names the component, its packages (`eh_os_contract_auth`
and the others) and the interfaces it produces (`eh_os_contract.api/v1`,
`eh_os_contract.graph/v1`) by that name. Its plugin's tags before `ehos-contract-plugin-v0.15.0`
are `eh-os-contract-plugin-vX.Y.Z`.

In ehos-tools only `ehosctl`'s release is marked latest, because mise installs `ehosctl` as
`github:EmpoweredHouse/ehos-tools` and takes the release GitHub marks latest.

## Versions

- Every released package follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html). Before
  1.0.0 a minor version may break what the one before it offered, and the changelog says so.
- Between releases, a package keeps the version of its last release. For example, `main` of eh-os
  holds 0.34.0 from the release of 0.34.0 until the release of 0.35.0. The commit tells one build
  from another: `GET /api/v1` and `ehosctl --version` give it.
- Only the release workflow changes a version, in the pull request that it opens. CI's Changelog
  check fails any other pull request that changes a version.
- A requirement on another component names a released version, for example `>= 0.3.0`. It never
  names a version with a pre-release part.
- Between releases, a repository can pin another component at a commit on the `main` of that
  component. A pin is in `mix.lock`, in a workflow, or in the plugin marketplace. CI's Pins check fails a
  pull request whose new pin names a commit that is not on that `main`. A release accepts a pin
  only when a protected release tag names its commit.
- In eh-os the chart's `version` and `appVersion` are EHOS's version (`deploy/charts/ehos/Chart.yaml`),
  and a release pushes the chart to `oci://ghcr.io/empoweredhouse/charts/ehos` under that version.
  The release workflow changes `mix.exs` and these two lines of `Chart.yaml`. The chart's
  `README.md` does not name the version, so `helm-docs` does not need to run again.

## The changelog

Every package keeps a `CHANGELOG.md` for whoever uses the package, in
[Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/). Nobody edits it by hand. A pull
request adds a changelog fragment, and a release writes the fragments into `CHANGELOG.md`.
[changie](https://changie.dev) writes and reads the fragments.

- **Every change that a user of the package can see adds a fragment, in its own pull request.**
  Such a change can be a route, a command, a chart value, the schema of a document, or the public
  API of a library. Run `changie new` at the root of the repository. It asks for the package, the
  kind of change, the line, whether the change breaks something, and the issue. It writes a file
  in `.changes/unreleased/`. The name of the file starts with the package and a hyphen, as in
  `ehos-Fixed-20261214-093000.yaml`. If you write a fragment by hand, give it such a name, with the
  extension `.yaml`. A release does not open while a fragment of its component has another name.
  In eh-os, the Changelog check fails a pull request that adds such a fragment.
- **A pull request with no fragment says why**, on a line of its description:
  `No changelog: <why>`. CI's Changelog check fails it otherwise. A fragment that the pull request
  changes, and does not add, holds the line of another change, so it does not count.
- **The kinds are those of Keep a Changelog:** `Added`, `Changed`, `Deprecated`, `Removed`, `Fixed`
  and `Security`.
- **A breaking change answers "Yes" to Breaking.** Its line then starts with `**Breaking:**`.
- **The issue has the form `owner/repo#n`**, for example `EmpoweredHouse/eh-os#1981`. The line
  ends with it.
- **A line says what changed for its reader**, in their words. It is not a commit message. It names
  no internal module, unless the module is the public API of the package.
- **A pull request that moves a pin carries the visible changes of the pinned component.** A
  change in the component reaches the users of the package when the pin moves. These users read the
  notes of the package, not those of the component. So the pull request reads the notes of the
  component between the old commit and the new commit. For example, in the repository of the
  component, run `git diff <old> <new> -- '.changes/unreleased/<component>-*' .changes/<component>/`
  and read the lines that it adds. A line that the component already held at the old commit, in a
  fragment or in its `CHANGELOG.md`, is not new. A release moves fragments into
  `.changes/<component>/X.Y.Z.md`, so the diff shows them again. For each new line that a user of
  the package can see, the pull request adds a fragment of the package:
  - the line starts with the name of the component, for example "`ehos_design`: …";
  - the kind stays the same;
  - a `Security` line of code that the package runs is always a line that a user can see;
  - a breaking line stays breaking: it answers "Yes" to Breaking;
  - another marker of the component, such as `**Moves a verdict:**`, goes in the text of the line,
    after the name of the component. ehos_contract writes that marker from a field of its fragment;
  - the issue is the issue of the line in the component, as `owner/repo#n`.

  In a public repository, the line keeps only what that repository accepts, as `CONTRIBUTING.md` in
  eh-os says in "What leaves eh-os". If the issue of the component may not appear there, the
  fragment gives an issue of that repository. The issue of the pull request is an example.

  The pull request says `No changelog: <why>` only when no new line of the component reaches a user
  of the package. The reason says so. A pin that only the tests use has no such line.

A release moves the fragments of a package into `.changes/<package>/X.Y.Z.md`. Then it writes
`CHANGELOG.md` again, from those files and the header in `.changes/header.tpl.md`. So
`CHANGELOG.md` has a section `## [X.Y.Z] - YYYY-MM-DD` for each release, and no section for the
changes that are not released yet. The fragments in `.changes/unreleased/` hold those changes.

## Make a release

The release workflow makes a release in one pull request. The maintainer starts it, and an
administrator merges it. The workflow has three stages: `ehos-release-open.yml`,
`ehos-release-merged.yml` and `ehos-release-tag.yml` of ehos-tools. Each repository calls them from
its own `release-pull-request.yml`, at one commit of ehos-tools. It runs its own costly checks
between `merged` and `tag`.
The workflow acts as the release App of the repository. The rulesets of the repository let only
that App push a release branch, and only that App and the administrators create a release tag.

Before the first release, the maintainer sets up each repository one time, as
[the set-up page of `ehos_release`](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehos_release/docs/set-up-a-repository.md)
says: the App, its environment `release-app` and the rulesets. In eh-os, the maintainer also sets
the repository variable `RELEASE_BOT_SLUG` to the slug of the App, in lowercase. Set it before the
first release. Without it, the pull request of a release fails the Changelog and "Links an issue"
checks, and CI runs the cluster tests on it.

1. **Start the release.** Run
   `gh workflow run release-pull-request.yml -f action=open -f component=<component>`. The
   component is a key of `.github/ehos-release.json`, for example `ehos` in eh-os.
2. **The workflow opens the pull request of the release**, on the branch
   `release/<component>-X.Y.Z`. Before that, it checks the fragments and the pins of the
   repository. The pull request changes the version files, the changelogs and `.changes/`, and
   nothing else. Its description holds the notes of the release. In eh-os, no cluster tests run on
   it.
3. **Read the notes, and merge the pull request.** The workflow tags only a merge by an
   administrator. If another person merges it, the workflow opens an issue, and `main` keeps a
   version that has no tag.

   Before you merge, make sure that the pull request removes each fragment of its component on
   `main`:

   - List the files that the pull request changes: `gh pr diff <number> --name-only`.
   - List the fragments of the component on `main`: the files in `.changes/unreleased/` whose
     `project:` line names one of the component's `changie_projects` in
     `.github/ehos-release.json`. In eh-os, run
     `grep -l '^project: ehos$' .changes/unreleased/*` on `main`.
   - Each of these fragments must also be in the list of the pull request.

   If a fragment of the component is not in the list, do not merge. The workflow refuses a merge
   commit that keeps a fragment of the component, and the version gets no tag. Refresh the pull
   request: run
   `gh workflow run release-pull-request.yml -f action=refresh -f component=<component>`. The
   workflow computes the release again on the current `main`, and pushes it to the same branch.
   If the refresh fails because the fragments now give a higher version, close the pull request,
   delete its branch, and start the release again. If `main` changes before you merge, compare
   again.
4. **The workflow checks the merge commit again.** Then it runs the costly checks of the repository
   on it, one time and with no cache. In eh-os, these checks are every tier of the cluster tests.
5. **The workflow tags the merge commit** `<tag prefix>X.Y.Z`, as the App. The tag is annotated,
   and its message names the run of the workflow: `ehos-release: run <id>`.
6. **The release job of the repository publishes the tag.** It stops, and publishes nothing, if:
   - the tag does not have the form of its component;
   - the commit of the tag is not on `main`, or the tag moved after the job started;
   - the version in `mix.exs` differs from the version of the tag;
   - the changelog has no section for the version, or an empty one;
   - in eh-os, CI published no image index for the commit, or the index says that CI built it from
     another commit. If the tag came before CI on `main` finished, run the job again after CI
     finishes;
   - in eh-os, the run that the tag names did not pass every tier of the cluster tests on the
     commit, with every shard successful;
   - in eh-os, the version of the chart differs from the version in `mix.exs`;
   - in eh-os, `deploy/tofu` does not have the module of a provider or the cloud-init template;
   - in eh-os, GHCR gives the chart another digest than `release.json` names;
   - in eh-os, `release.json` has no `oldest_kubernetes`, or another value than the one the job
     proved, or the job could not prove it on that Kubernetes.

   Otherwise it publishes a GitHub release. The notes of the release are the section of its
   version, and the release carries `release.json`. In eh-os, the job also publishes the chart in
   GHCR and the archive of the modules.

The fragments give the lowest version of the release. A fragment that adds, changes, deprecates or
removes something gives the next minor version. A fix or a security fix gives the next patch,
unless it breaks something. To release a higher version, add `-f version=X.Y.Z` when you start the
release. The release adds no commit after the merge, so `main` keeps the version of the release.

If the merge commit fails a check of the workflow, or a costly check fails, the workflow does not
tag the commit. It opens an issue that says why. If the workflow fails before it decides, it opens
the issue "The release workflow fails before it decides", or comments on it when it is open. The
issue names the commit and the run. Read that run of `release-pull-request` to find the cause.

First, check if the tag `vX.Y.Z` exists: `git ls-remote --tags origin vX.Y.Z`. If it exists, the
workflow tagged the commit before it failed, and a new run refuses the commit. Then read the run of
the release job for that tag, and rerun its failed jobs in the Actions tab.

If the tag does not exist, repair the cause, then run
`gh workflow run release-pull-request.yml -f action=tag -f commit=<the whole SHA of the merge commit>`.
This run checks the commit again, runs the costly checks again, and tags the commit. Use it only
when the cause is outside the commit, such as a runner that failed or a setting of the
repository.

If the cause is in the merge commit itself, a new run checks the same commit and fails again. Its
code can fail a costly check, or a person who is not an administrator merged it. The release pull
request used the fragments, so a new release needs new ones:

1. Open a pull request of its own. Add one fragment for each line of the section of the failed
   version, so that the next release carries them. If the code caused the failure, fix it in the
   same pull request, and add a fragment for the fix.
2. Merge that pull request, then start a new release with `-f action=open`. The new release
   takes the version after the failed one.

The failed version keeps its section in `CHANGELOG.md` and `.changes/ehos/`, and has no tag and
no GitHub release.

The release job can also be started by hand on a commit of `main`: in eh-os `gh workflow run Release -f
ref=main`, in ehos_contract `gh workflow run release.yml -f ref=main`, for `ehos_app`,
`ehos_design` and `ehos_platform` `gh workflow run release-package.yml -f package=<package> -f ref=main`, and for
`ehosctl`, whose binaries CI builds from the branch it runs on, CI itself on `main`
(`gh workflow run CI --ref main`).
It then writes into its summary what a release of that commit would publish, with the section of
its version as the notes, and publishes nothing. Use it to check a release job before its first
tag. To read the notes of the next release, read the description of its pull request.

A job that compiles or runs the package's code never holds a token that can write to the
repository. Preparing the notes and `release.json` is one job, with read access only; publishing
them is another, which runs only `gh`, in the environment `release`, and checks first that the
tag still names the commit prepared. In eh-os what installs the release, and the notes, are made
by a third job before them, which compiles nothing. A fourth job fetches the dependencies that
preparing compiles, with read access only, and compiles nothing. A fifth job, with read access
only, compiles `ehos_platform` before the third job, to read the k3s that the cluster tests run
on. It compiles only a commit on `main`. The third job takes one value from it, and checks its
form and that it was read from the same commit. When the job "Oldest Kubernetes"
proves the oldest Kubernetes, it runs the code of the cluster tests, with read access only, after
Prepare. Each publishing job holds one permission to write, to push the chart or to create the
release. It checks first that `release.json` names exactly what that third job made, and that
each file is the one that the third job or Prepare hashed. So code compiled while `release.json`
was written cannot change the chart, the modules or the notes. If the code of the cluster tests
puts another `release.json` in place of Prepare's, the release stops. Which tags may be
released is that environment's deployment rule and the repository's tag ruleset, the
maintainer's settings; who must approve a release is
the environment's too.

The section is taken with [parse-changelog](https://github.com/taiki-e/parse-changelog) and the
release published with `gh release create`. In ehos_contract the notes are each package's
section, under the package's name. A release's description holds at most 125,000 characters, so
ehos_contract also attaches the notes as `notes.md`, and when they are longer the description
only points to it and to each changelog at the tag; a reader of a release's notes reads
`notes.md` when it is there.

### A published release cannot change

Releases are immutable in eh-os, ehos-tools and ehos_contract: each repository has the setting on.
The setting covers each release published since 29 November 2026. An earlier one can still be
changed. After a release is published, GitHub refuses to add, replace or remove its files, and refuses to
move its tag. GitHub also signs an attestation of the release and the digests of its files.

- **Each release job creates the release with all its files**, in one `gh release create`. No job
  adds a file to a release after it is published.
- **If a published release is wrong, release the next version.** A fix is a patch release, as
  "Versions" says. The wrong release stays as it is.
- **A job that stopped before it published can run again**, because no release exists yet.
- **Check that a release is the one that was published**:
  `gh release verify <tag> --repo EmpoweredHouse/<repository>` checks the attestation, and
  `gh release verify-asset <tag> <file> --repo EmpoweredHouse/<repository>` checks a downloaded
  file against it.

## Interfaces

What has to match between components is the interface between them, named and versioned as the
documents already are, `<name>/v<N>`:

| Interface | What it is | Produced by | Accepted by |
| --- | --- | --- | --- |
| `ehos.api` | EHOS's API | `ehos` | `ehosctl`, a workload reading the people, asking what they may do or sending mail |
| `ehos.yaml` | An application's `ehos.yaml` ([ehos-yaml.md](ehos-yaml.md)) | `ehos_app`'s template | `ehos`, and `ehos_contract_auth`, which carries it into the manifest |
| `ehos.manifest` | An application's manifest ([manifest.md](manifest.md)) | `ehos_contract` | `ehos` |
| `ehos.credential` | The credential EHOS issues (D-33) | `ehos` | `ehos_contract_auth` |
| `ehos_contract.api` | An application's routes, `/api/commands\|records\|queries/<app>.<name>` | `ehos_contract` | `ehosctl call` |
| `ehos_contract.graph` | A contract's, a process module's or a domain's graph of what it declares, the `graph.v1` document (`mix ehos_contract.graph`) | `ehos_contract` | `ehos_contract_graph`; `ehos`, with a deployment or a build ([D-123](adr/0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md)) |
| `ehos.bundle` | The index of a bundle, `bundle.json`: the files a deployment of one image takes ([bundle.md](bundle.md)) | `ehos_contract` | `ehos`, with a build; `ehosctl`, which registers a build from a bundle |
| `ehos.assistant` | The capabilities an application opens to AI assistants, the assistant document | `ehos_contract` | `ehos`, with a deployment or a build ([D-214](adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md)) |

A document's version is in the document (`schema:`), and the API's in its URL, `/api/v1`. Before
1.0 `ehos.api/v1` may still change in a minor release, with a **Breaking:** line; `/api/v2` opens
only when old clients must keep working past a break. The routes answered at `/api/…` before,
and still do through 0.5, each call they accept answered with a `deprecation` header (RFC 9745)
and logged with who made it; 0.6 removes them. A
page's `link` to the next one names its `/api/v1` path, whichever path the page was asked at.
`ehos.credential` and `ehos_contract.api` carry theirs only in releases. A graph document names
its own, `ehos_contract.graph.v1`, or `eh_os_contract.graph.v1` under the contract library's earlier
name, which EHOS takes as well (#963), and changes only by addition: a reader of `/v1` reads every
later one by ignoring what it does not know, a key, a kind or a value added since. EHOS skips a
graph document of another version and keeps the deployment it came with (D-123).

A version is raised when a consumer of the previous one would read the new one wrongly. A
consumer and a producer work together when what the consumer accepts includes what the producer
produces, and each one's `requires` holds. A graph document is optional to a deployment, so an EHOS
that accepts only `ehos_contract.graph/v1` still works with an `ehos_contract` that produces a
later version: it will skip those documents and draw nothing of them (D-123). A check of what works
together, built from `accepts` and `produces`, has to treat this interface as optional.

## What an installation says about itself: `GET /api/v1`

Any credential for EHOS's API may ask, an application's workload's included, with or without an
agreement to read the people, and needs no capability; at most 600 calls a minute per principal. The answer is
`Ehos.Version.describe/1`, the same fields as EHOS's `release.json` without `schema` and `image`,
and the routes of `/api/v1`, read from the router:

```json
{
  "component": "ehos",
  "version": "0.34.0",
  "commit": "<the commit the image was built from, or null>",
  "produces": ["ehos.api/v1", "ehos.bus/v1", "ehos.credential/v1"],
  "accepts": ["ehos.yaml/v1", "ehos.yaml/v2", "ehos.yaml/v3",
              "ehos.manifest/v1", "ehos.manifest/v2", "ehos.manifest/v3",
              "ehos.bundle/v1", "ehos.bundle/v2", "ehos.bundle/v3", "ehos.bundle/v4",
              "ehos_contract.graph/v1", "eh_os_contract.graph/v1", "ehos.assistant/v1",
              "ehos.ei_export/v1"],
  "requires": {"ehosctl": ">= 0.3.0"},
  "routes": [{"method": "GET", "path": "/api/v1/audit"}]
}
```

- `requires.ehosctl` is the oldest `ehosctl` this EHOS serves in full. It is raised in the pull
  request that changes or removes a route `ehosctl` uses. The fragment of that change answers
  "Yes" to Breaking.
- `accepts` lists each version of each document that EHOS reads with a deployment or a build:
  `ehos.yaml`, the manifest, the bundle's index, the graph document under both names of the
  contract library, the assistant document, and the export document of the role `ei`. Each module
  that reads a format gives its own versions, so the list and what EHOS reads agree.
- A graph document names its version with a dot, `ehos_contract.graph.v1`. `accepts` names the
  same version as an interface, `ehos_contract.graph/v1`.
- `routes` lists every route below `/api/v1`, so a client can tell an EHOS that lacks one before
  calling it.
- Without a credential the answer is 401, as for every route of the API.

## `release.json`

Every release carries `release.json`, schema `ehos.release/v1`. A field is only ever added to it.

| Field | Type | Meaning |
| --- | --- | --- |
| `schema` | string | `ehos.release/v1` |
| `component` | string | `ehos`, `ehosctl`, `ehos_app`, `ehos_design`, `ehos_platform` or `ehos_contract` |
| `version` | string | the release's version, equal to its tag's |
| `commit` | string | the commit the tag names |
| `produces` | list of strings | the interfaces it produces, `<name>/v<N>` |
| `accepts` | list of strings | the interfaces it accepts, `<name>/v<N>`, every version it still reads |
| `requires` | object | a component's or a package's name to an Elixir version requirement, `">= 0.3.0"`; for `ehos_app`, what it writes into a new application |
| `image` | string | `ehos` only: the image index, `ghcr.io/empoweredhouse/ehos@sha256:…` |
| `chart` | string | `ehos` only: the chart, `oci://ghcr.io/empoweredhouse/charts/ehos@sha256:…` |
| `modules` | object | `ehos` only: the OpenTofu modules, `{"asset": "ehos-modules.tar.gz", "sha256": "<64 hex>"}`, the release's asset of that name |
| `migrates` | boolean | `ehos` only: whether the governance database's migrations changed since the previous release |
| `oldest_kubernetes` | string | `ehos` only: the oldest Kubernetes, `major.minor`, that a local cluster may run for the release, as "[The oldest Kubernetes](#the-oldest-kubernetes)" says |
| `pins` | object | `ehosctl` only: component name to the version it creates from, `{"ehos_app": "0.6.1"}` |
| `packages` | object | `ehos_contract` only: each package's name to its version |

EHOS's, written by `mix ehos.release.file` from `Ehos.Version`:

```json
{
  "schema": "ehos.release/v1",
  "component": "ehos",
  "version": "0.5.0",
  "commit": "<the tag's commit>",
  "produces": ["ehos.api/v1", "ehos.bus/v1", "ehos.credential/v1"],
  "accepts": ["ehos.yaml/v1", "ehos.yaml/v2", "ehos.yaml/v3",
              "ehos.manifest/v1", "ehos.manifest/v2", "ehos.manifest/v3",
              "ehos.bundle/v1", "ehos.bundle/v2", "ehos.bundle/v3", "ehos.bundle/v4",
              "ehos_contract.graph/v1", "eh_os_contract.graph/v1", "ehos.assistant/v1",
              "ehos.ei_export/v1"],
  "requires": {"ehosctl": ">= 0.3.0"},
  "image": "ghcr.io/empoweredhouse/ehos@sha256:<64 hex>",
  "chart": "oci://ghcr.io/empoweredhouse/charts/ehos@sha256:<64 hex>",
  "modules": {"asset": "ehos-modules.tar.gz", "sha256": "<64 hex>"},
  "migrates": true,
  "oldest_kubernetes": "1.37"
}
```

### What installs a release of EHOS

[D-92](adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md):
`release.json` names everything an installation of the version needs, so nobody needs a checkout
of eh-os or copies a digest from CI.

- **`image`**, the image index CI published for the release's commit, checked to say it was built
  from it.
- **`chart`**, `deploy/charts/ehos` at the commit, as `helm package` makes it. Helm writes the
  package's modification time into the chart's manifest, so the job gives it the commit's time,
  pushes it to a registry of its own to learn its digest, and the release pushes the same package
  to GHCR and stops if GHCR's digest differs. A run by hand shows that digest. A version keeps the
  chart it was first pushed with: a release whose version GHCR holds at another digest stops, and
  one run again after it stopped finds the same digest and pushes nothing. With reviewers on the
  environment `release`, a release is approved twice, once to push the chart and once to publish;
  a release left unapproved is run again. Read it by its digest:

  ```sh
  helm pull oci://ghcr.io/empoweredhouse/charts/ehos@sha256:<64 hex>
  ```

- **`modules`**, `deploy/tofu` at the commit: every provider's module, its lock file and the
  cloud-init template, archived by `git archive` with the checkout's paths, so each module still
  finds `../cloud-init/`. git gives every file the commit's time, so on the same runner a commit
  makes the same archive, and a run by hand shows the SHA-256 its release will carry. Check it
  before unpacking:

  ```sh
  gh release download v0.5.0 --repo EmpoweredHouse/eh-os --pattern ehos-modules.tar.gz
  shasum -a 256 ehos-modules.tar.gz    # prints modules.sha256
  ```

- **`migrates`**, `true` when `priv/repo/migrations` differs between the release's commit and the
  previous release: the highest published release whose tag is in the commit's history, other
  than the commit's own. A tag whose release stopped does not count, so its migrations count
  towards the next release. With no release before it, it is `true`. An upgrade that passes over
  any release that `migrates` changes the governance database, and migrations do not run
  backwards.

### The oldest Kubernetes

`ehosctl local` runs a released EHOS in a k3d cluster on a person's computer. It is not
released yet: [#2893](https://github.com/EmpoweredHouse/eh-os/issues/2893) adds it. k3d
cannot move a cluster to another version of Kubernetes. So each release of EHOS names the oldest
Kubernetes that a local cluster may run for it, in `oldest_kubernetes`. `ehosctl` refuses to
upgrade an older cluster, and changes nothing there.

- **The value is `major.minor`**, for example `1.37`. It is 1.37 today, because a policy of EHOS
  refuses each new pod on 1.36 after the policy is made again.
- **The `kubeVersion` of the chart is another value.** It is lower, because `helm install` only
  warns on a cluster that `ehosctl` did not make.
- **The release job proves the value.** The variable `OLDEST_K3S` of `.github/workflows/release.yml`
  names a k3s of that Kubernetes, and `Ehos.Version` names its `major.minor`. A test holds the two
  equal.
  - If it is the same Kubernetes as the k3s that `ehos_platform` pins, the cluster tests that
    passed on the commit prove it.
  - If it is older, the job "Oldest Kubernetes" makes a cluster on `OLDEST_K3S`. It installs the
    newest release and the commit over it, deploys an application, and makes the isolation policy
    again. If one of these fails, the release stops. A run by hand of the release job runs it too.
  - If it is newer, the release stops: no test ran EHOS on that Kubernetes.
- **Lower the value only with a k3s that EHOS works on**, in `OLDEST_K3S` and in `Ehos.Version`
  together. Raise it when a release needs a newer Kubernetes. A person with an older local cluster
  then runs `ehosctl local down` and `ehosctl local up`, and loses the data of the cluster.

A release published before this field has no `oldest_kubernetes`. A published `release.json`
does not change, so `ehosctl local` refuses such a release.
