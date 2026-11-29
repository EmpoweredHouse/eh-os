# Releases

How EHOS and the components around it are versioned, how a release is made, and what each release
says about itself, as
[D-91](adr/0091-every-component-releases-the-same-way-and-says-which-interfaces-it-produces-and-accepts.md)
decided. The same rules hold in eh-os, ehos-tools and ehos_contract; this page is where they are
written down, and the other two repositories link here.

## Components and their tags

A tag names what is released together. Pushing a tag is the maintainer's decision; everything after
it is CI's.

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
an application required `eh_os_contract_auth` `~> 0.1.0-dev` while the engine was at 0.3.0, and one
shared number would break it. At a release, each package with lines under `## [Unreleased]` moves
to its own next version, and the tag follows the engine's. So every release moves the engine: one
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
- Between releases a package's version is the next minor version with `-dev`: `0.5.0-dev` after
  `0.4.0`. SemVer orders `0.5.0-dev` after `0.4.0` and before `0.5.0`, so a requirement
  `>= 0.5.0-dev` is met by the builds on the way to 0.5.0 and by 0.5.0 itself.
- Only a release's pull request sets a version without `-dev`, and only the pull request after
  its tag moves to the next `-dev`. A feature's pull request never changes the version. In eh-os
  both are commits pushed to `main` directly, without a pull request (`CONTRIBUTING.md`, "Commits
  and pull requests").
- In eh-os the chart's `version` and `appVersion` are EHOS's version (`deploy/charts/ehos/Chart.yaml`),
  and a release pushes the chart to `oci://ghcr.io/empoweredhouse/charts/ehos` under that version.
  A change of the version in eh-os changes `mix.exs` and these two lines of `Chart.yaml`. The
  chart's `README.md` does not name the version, so `helm-docs` does not need to run again.

## The changelog

Every package keeps a `CHANGELOG.md`, written by hand for whoever uses the package, in
[Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/):

- **Every change a user of the package can see gets a line under `## [Unreleased]`, in its own pull
  request.** That covers a route, a command, a chart value, a document's schema, and a library's
  public API. A pull request with no such line says why on a line of its description,
  `No changelog: <why>`, and CI's Changelog check fails it otherwise.
- **The format is Keep a Changelog as written:**
  - one `## [Unreleased]`, and `## [X.Y.Z] - YYYY-MM-DD` for each release;
  - only the subsections `Added`, `Changed`, `Deprecated`, `Removed`, `Fixed` and `Security`;
  - prose only between a heading and its first subsection;
  - no link references at the end: the GitHub release is the link.
- **A breaking change starts its line with `**Breaking:**`**, under the subsection it belongs to.
- **A line says what changed for its reader**, in their words. It is not a commit message: no
  internal module names unless they are the package's public API.

## Making a release

1. **The release's pull request** sets the version (`X.Y.Z`, no `-dev`) as "Versions" says, and
   moves the lines under `## [Unreleased]` to a new `## [X.Y.Z] - YYYY-MM-DD`, leaving
   `## [Unreleased]` empty.
2. **It is merged**, and CI on `main` passes. In eh-os that includes Publish index, whose image the
   release names, and a run by hand of the release job on that commit shows the notes the tag will
   publish. In eh-os, every tier of the cluster tests must also pass on that commit. A nightly run
   has not tested it yet, so start that run by hand and wait for it to pass:
   `gh workflow run CI --ref main -f full=true -f commit=<the commit's whole SHA>`.
3. **The maintainer tags the merge commit and pushes the tag.**
4. **The repository's release job runs on the tag.** It stops, publishing nothing, if:
   - the tag is not of its component's form;
   - its commit is not on `main`, or the tag was moved after the run started;
   - the version in `mix.exs` differs from the tag's;
   - the changelog has no section for it, or an empty one;
   - in eh-os, no image index was published for the commit, or the index says it was built from
     another. If the tag came before CI on `main` finished, the job is run again once it has;
   - in eh-os, no run of CI on `main` passed every tier of the cluster tests on the commit, with
     every shard successful. A run of a pull request does not count;
   - in eh-os, the chart's version differs from `mix.exs`'s, `deploy/tofu` lacks a provider's
     module or the cloud-init template, or GHCR gives the chart another digest than the one
     `release.json` names.

   Otherwise it publishes a GitHub release whose notes are the section and which carries
   `release.json`; in eh-os also the chart, in GHCR, and the modules' archive.
5. **The next pull request** moves the version to the next minor's `-dev`. It changes the version
   as "Versions" says, and nothing a user sees. Its description says
   `No changelog: the next -dev after X.Y.Z`. In ehos_contract, while applications follow its
   `main` (ehos-tools' T-05), it is the next patch's `-dev` instead: they require `~> X.Y.0-dev`,
   which the next minor's would refuse.

The job can also be started by hand on a commit of `main`: in eh-os `gh workflow run Release -f
ref=main`, in ehos_contract `gh workflow run release.yml -f ref=main`, for `ehos_app`,
`ehos_design` and `ehos_platform` `gh workflow run release-package.yml -f package=<package> -f ref=main`, and for
`ehosctl`, whose binaries CI builds from the branch it runs on, CI itself on `main`
(`gh workflow run CI --ref main`).
It then writes into its summary what a release of that commit would publish, with the section of
its version as the notes, or `## [Unreleased]` for a `-dev` version, and publishes nothing: how a job is checked before its first tag,
and how a release's notes are read before the tag.

A job that compiles or runs the package's code never holds a token that can write to the
repository. Preparing the notes and `release.json` is one job, with read access only; publishing
them is another, which runs only `gh`, in the environment `release`, and checks first that the
tag still names the commit prepared. In eh-os what installs the release, and the notes, are made
by a third job before them, which compiles nothing. A fourth job fetches the dependencies that
preparing compiles. It holds the permission to start a workflow, which getting a token for
EHOS's private dependencies needs, and compiles nothing. Each publishing job holds one permission to
write, to push the chart or to create the release, and checks first that `release.json` names
exactly what that third job made, and that each file is the one it hashed: code compiled while
`release.json` was written cannot change the chart, the modules or the notes. Which tags may be
released is that environment's deployment rule and the repository's tag ruleset, the
maintainer's settings; who must approve a release is
the environment's too, where the GitHub plan allows reviewers on a private repository.

The section is taken with [parse-changelog](https://github.com/taiki-e/parse-changelog) and the
release published with `gh release create`. In ehos_contract the notes are each package's
section, under the package's name. A release's description holds at most 125,000 characters, so
ehos_contract also attaches the notes as `notes.md`, and when they are longer the description
only points to it and to each changelog at the tag; a reader of a release's notes reads
`notes.md` when it is there.

### A published release cannot change

Releases are immutable in eh-os, ehos-tools and ehos_contract: each repository has the setting on.
After a release is published, GitHub refuses to add, replace or remove its files, and refuses to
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
| `ehos.api` | EHOS's API | `ehos` | `ehosctl`, a workload reading the people |
| `ehos.yaml` | An application's `ehos.yaml` ([ehos-yaml.md](ehos-yaml.md)) | `ehos_app`'s template | `ehos`, and `ehos_contract_auth`, which carries it into the manifest |
| `ehos.manifest` | An application's manifest ([manifest.md](manifest.md)) | `ehos_contract` | `ehos` |
| `ehos.credential` | The credential EHOS issues (D-33) | `ehos` | `ehos_contract_auth` |
| `ehos_contract.api` | An application's routes, `/api/commands\|records\|queries/<app>.<name>` | `ehos_contract` | `ehosctl call` |
| `ehos_contract.graph` | A contract's, a process module's or a domain's graph of what it declares, the `graph.v1` document (`mix ehos_contract.graph`) | `ehos_contract` | `ehos_contract_graph`; `ehos`, a domain's, with a deployment, decided, not built yet ([D-123](adr/0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md)) |

A document's version is in the document (`schema:`), and the API's in its URL, `/api/v1`. Before
1.0 `ehos.api/v1` may still change in a minor release, with a **Breaking:** line; `/api/v2` opens
only when old clients must keep working past a break. The routes answered at `/api/…` before,
and still do through 0.5, each call they accept answered with a `deprecation` header (RFC 9745)
and logged with who made it; 0.6 removes them. A
page's `link` to the next one names its `/api/v1` path, whichever path the page was asked at.
`ehos.credential` and `ehos_contract.api` carry theirs only in releases. A graph document names
its own, `ehos_contract.graph.v1`, or `eh_os_contract.graph.v1` under the contract library's earlier
name, which EHOS takes as well (#963), and changes only by addition: a reader of `/v1` reads every
later one by ignoring what it does not know, a key, a kind or a value added since. EHOS will skip
a graph document of another version and keep the deployment it came with (D-123, not built yet).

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
  "version": "0.5.0-dev",
  "commit": "<the commit the image was built from, or null>",
  "produces": ["ehos.api/v1", "ehos.bus/v1", "ehos.credential/v1"],
  "accepts": ["ehos.yaml/v1", "ehos.yaml/v2", "ehos.yaml/v3",
              "ehos.manifest/v1", "ehos.manifest/v2", "ehos.manifest/v3"],
  "requires": {"ehosctl": ">= 0.3.0-dev"},
  "routes": [{"method": "GET", "path": "/api/v1/audit"}]
}
```

- `requires.ehosctl` is the oldest `ehosctl` this EHOS serves in full. It is raised in the pull
  request that changes or removes a route `ehosctl` uses, beside that change's **Breaking:** line.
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
| `requires` | object | a component's or a package's name to an Elixir version requirement, `">= 0.3.0-dev"`; for `ehos_app`, what it writes into a new application |
| `image` | string | `ehos` only: the image index, `ghcr.io/empoweredhouse/ehos@sha256:…` |
| `chart` | string | `ehos` only: the chart, `oci://ghcr.io/empoweredhouse/charts/ehos@sha256:…` |
| `modules` | object | `ehos` only: the OpenTofu modules, `{"asset": "ehos-modules.tar.gz", "sha256": "<64 hex>"}`, the release's asset of that name |
| `migrates` | boolean | `ehos` only: whether the governance database's migrations changed since the previous release |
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
              "ehos.manifest/v1", "ehos.manifest/v2", "ehos.manifest/v3"],
  "requires": {"ehosctl": ">= 0.3.0-dev"},
  "image": "ghcr.io/empoweredhouse/ehos@sha256:<64 hex>",
  "chart": "oci://ghcr.io/empoweredhouse/charts/ehos@sha256:<64 hex>",
  "modules": {"asset": "ehos-modules.tar.gz", "sha256": "<64 hex>"},
  "migrates": true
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
  helm registry login ghcr.io --username <you> --password-stdin   # while the repository is private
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
