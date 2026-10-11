---
status: proposed
date: 2026-10-11
decision-makers: []
consulted: []
---

# D-91 · An installation says what it accepts, as an API level and the schemas it checks; a release publishes its changelog section and what it declares; `ehosctl` takes what is accepted from the installation and what is newer from the releases

## Context and problem statement

Stage 7's step 13 gives a developer `ehosctl versions`, `ehosctl changelog` and a notice when a newer
`ehosctl` exists ([ROADMAP.md](../ROADMAP.md#stage-7--ehosctl)). What it reports on:

- `ehosctl` itself;
- the EHOS the installation runs;
- in an application's directory, its template (`ehos_app`), contract engine (`eh_os_contract`) and
  design system (`ehos_design`).

Stage 13's `ehosctl upgrade` will read the same data to move an installation to a later EHOS.

Nothing answers "what works with what" today:

- **EHOS states its version nowhere a client can read.** `mix.exs` says 0.4.0 and the tag `v0.4.0`
  exists. Every build of `main` since then also calls itself 0.4.0, while serving Stage 7's routes,
  which 0.4.0 did not have. CI publishes an image for each commit of `main`, tagged `sha-<commit>`
  and `main` ([D-78](0078-the-ehos-image-is-published-for-amd64-and-arm64-under-one-digest-built-natively-on-each.md)).
  It does not run on a tag, and eh-os has no GitHub releases. An installation is installed and
  upgraded by the image index's digest (`mix ehos.install --digest`,
  [D-79](0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md)).
- **EHOS's API is not versioned.** Its routes change from stage to stage. An `ehosctl` built for
  one installation can be newer or older than another installation's EHOS, and today it learns that
  only from a 404 in the middle of a command.
- **EHOS does not see an application's libraries.** It checks the documents a deployment carries:
  - the `ehos.yaml`, in one of the schemas `ehos.yaml/v1`–`v3`
    ([D-51](0051-ehos-yaml-is-defined-by-ehos.md));
  - the manifest, `ehos.manifest/v1`–`v3`, which `eh_os_contract` writes.

  EHOS has no dependency on `eh_os_contract`, and cannot tell which commit of it wrote a manifest.
- **The releases say little a developer can act on.** ehos-tools publishes `ehosctl`'s releases
  (`v0.1.0` to `v0.2.0`) with GitHub's generated notes, a list of pull requests.
  - `ehos_app` and `ehos_design` have tags and no releases.
  - eh-os-contract has tags up to `v0.2.1`, 1450 commits behind its `main`, and no releases.
  - Generated applications follow its `main`
    ([T-05](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0005-a-generated-project-follows-eh-os-contract-main-while-it-tags-no-release.md)).
  - Every package keeps a `CHANGELOG.md` in the Keep a Changelog format.
- **mise picks `ehosctl`'s release by its tag.** It installs `ehosctl` as
  `github:EmpoweredHouse/ehos-tools`, and resolves `latest` to the release GitHub marks as latest.
  So which tags and releases ehos-tools publishes decides what `mise upgrade ehosctl` installs.

Newer is not always better. The newest `ehos_app` may write an `ehos.yaml` that the installation an
application deploys to does not accept yet. A tool that only compares version numbers would advise
exactly that. This record answers three questions:

1. what an installation declares it accepts;
2. what a release publishes;
3. how `ehosctl` decides between the two sources.

## Decision drivers

1. **Accepted means what the installation's own code accepts.** A declaration that is configured or
   written by hand beside the code drifts from it. A declaration about something the installation
   cannot check, such as a library's version, is a guess.
2. **Right between releases.** The local cluster, CI and every installation upgraded by digest run
   builds of `main` that are no release. Whatever the installation says has to be true of those
   builds too.
3. **A developer is never stopped by the check.** An answer that cannot be had is said, and the
   command runs. This applies offline, without a token, or on an installation older than the
   check itself.
4. **One source per fact.** What a release changed is its changelog section, already reviewed with
   the change. What a release declares is computed by its CI from its code, not retyped.
5. **Nothing new in the governance plane's path to the world.** The governance plane makes no call
   out of the cluster today, and this should not add one.
6. **Standard tools keep working.** mise installs and upgrades `ehosctl` as it does now, and an
   installation is still installed by its image's digest.

## Considered options

**What an installation declares**

1. **An API level and the oldest level still served, and the schemas its checks accept**, read
   from the running code.
2. **Version ranges both ways**: the installation names the oldest `ehosctl` version it accepts,
   and `ehosctl` the oldest EHOS version it speaks to.
3. **A versioned URL**, `/api/v1/…`, with a new prefix for each break.
4. **Nothing**: `ehosctl` calls a route and explains a 404 when it gets one.

**What a release publishes**

1. **Its `CHANGELOG.md` section as its notes, and `release.json`**, a small file of what the
   release declares, written by its CI.
2. **GitHub's generated notes**, as ehos-tools publishes them now.
3. **The changelog section alone**, with `ehosctl` reading what it needs from the prose.
4. **A compatibility table**, kept by hand in one repository.

**How `ehosctl` decides between the sources**

1. **The installation says what is accepted; GitHub's releases say what exists and what changed.**
2. **GitHub's releases alone**: the release of the installation's version says what it accepts.
3. **The installation alone**: EHOS reads GitHub's releases and passes them on.

## Decision outcome

Chosen options:

- **"An API level and the oldest level still served, and the schemas its checks accept"**;
- **"Its changelog section and `release.json`"**;
- **"The installation says what is accepted; GitHub's releases say what exists and what changed"**.

These are the only combination that is true of a build between releases (driver 2), computed from
code (drivers 1 and 4), and needs no call out of the cluster (driver 5).

### What an installation declares

`GET /api/version` answers any credential for EHOS's API, a person's or an agent's, as every route
of `/api` does (`EhosWeb.Plugs.APIAuth`). It needs no capability, because it says nothing about
what the installation holds:

```json
{
  "ehos": {"version": "0.5.0", "commit": "<the commit the image was built from>"},
  "api": {"level": 1, "oldest": 1},
  "accepts": {
    "ehos_yaml": ["ehos.yaml/v1", "ehos.yaml/v2", "ehos.yaml/v3"],
    "manifest": ["ehos.manifest/v1", "ehos.manifest/v2", "ehos.manifest/v3"]
  }
}
```

- **`ehos.version`** is `mix.exs`'s, and **`ehos.commit`** is given to the image when CI builds it.
  A build between releases is told apart by its commit, which is not the release's. Locally the
  commit is `null`.
- **`api.level`** is a whole number in eh-os's code.
  - It is raised by every change to `/api` that a client can come to rely on: a route, a field, a
    refusal's code.
  - It starts at 1 with this route, which counts every route `/api` has when it is merged.
- **`api.oldest`** is the lowest level whose clients this EHOS still serves in full. It is raised
  when a route or a field a client of that level used is removed or changed. Before 1.0 that is
  allowed in any minor version (`CHANGELOG.md`), and this is where it is said.
- **`accepts`** lists exactly the versions the checks take: `Ehos.Applications.EhosYaml`'s for
  `ehos.yaml`, `Ehos.Applications.Manifest.versions/0` for manifests. Nothing names an
  `eh_os_contract` or `ehos_app` version, because EHOS checks documents, not libraries.
- **One function** answers the route and writes the eh-os release's file, so the two cannot
  disagree.

**`ehosctl` is built for one level**, a whole number in its code, raised when it starts to use a
route of a later level. Against an installation of level `level` and oldest `oldest`:

- **`oldest` ≤ its level ≤ `level`**: compatible.
- **Its level < `oldest`**: the installation no longer accepts this `ehosctl`. The notice and
  `versions` say so, with `mise upgrade ehosctl`.
- **Its level > `level`**: the installation's EHOS is older than this `ehosctl` speaks. `versions`
  says so; a command whose route the installation lacks says which EHOS added it, and that the
  operator upgrades.
- **No `/api/version` (404)**: the installation predates this record. `ehosctl` counts it as
  level 0 and says so.

The installation refuses no client by its version: it says, and `ehosctl` decides. A refusal by
`User-Agent` would be easy to fake and would break scripts that call the API. A client too old
for a removed route gets that route's 404 regardless.

### What a release publishes

**Every release tag publishes a GitHub release, made by that repository's CI on the tag:**

| Repository | Tag | Notes | `release.json` declares |
| --- | --- | --- | --- |
| eh-os | `vX.Y.Z` on `main` | `CHANGELOG.md`'s section | `api` and `accepts`, as the route; `image`, the index's reference by digest, `ghcr.io/empoweredhouse/ehos@sha256:…` |
| ehos-tools | `vX.Y.Z` (`ehosctl`, unchanged) | `packages/ehosctl/CHANGELOG.md`'s section | `api.speaks`, its level; `template`, the `ehos_app` version it pins |
| ehos-tools | `ehos_app-vX.Y.Z` | `packages/ehos_app/CHANGELOG.md`'s section | `writes.ehos_yaml`, the schema its installer writes |
| ehos-tools | `ehos_design-vX.Y.Z` | `packages/ehos_design/CHANGELOG.md`'s section | nothing beyond the common fields |
| eh-os-contract | `vX.Y.Z` | each package's section for that version | `writes.manifest`, the schema `mix eh_os_contract.manifest` writes |

- **Every file has the same common fields**: `{"schema": "ehos.release/v1", "component", "version",
  "commit"}`. `docs/` describes the schema, and a field is only ever added.
- **The section is taken from the changelog by a Mix task in each repository.** The task fails when
  the section is missing or empty. A CI run started by hand writes the notes and the file and
  publishes nothing, which is how a workflow is checked before its first tag.
- **eh-os's release is made from the image `main` already published.** The image tagged
  `sha-<the tag's commit>` is looked up, and its index's digest is what the release names. eh-os
  tags a commit of `main` after `main`'s CI has passed on it, as ehos-tools tags today. If no index
  exists for the commit, the release stops and publishes nothing. No version tag is added to the
  image, because installations go by digest (D-79).
- **`ehosctl` keeps its `vX.Y.Z` tags.** The packages' releases are published with `--latest=false`,
  so `ehosctl`'s stays the one GitHub marks latest, and `mise upgrade ehosctl` keeps installing it
  (driver 6).

### How `ehosctl` decides

- **What is in use.**
  - `ehosctl`: its own version.
  - EHOS: the installation's `GET /api/version`.
  - `ehos_app`, `ehos_design` and `eh_os_contract`: the application's `mix.lock`.
  - The application's `ehos.yaml` schema: its `ehos.yaml`. Its manifest's schema: the manifest
    `verify` last wrote, else "run `ehosctl verify`".
  - A locked commit that is no release's is said as a commit. `eh_os_contract`, while T-05 holds,
    is reported as its commit and how many commits behind `main` it is.
- **What is newer, and what changed.** From each repository's GitHub releases:
  - for `ehosctl`, the release GitHub marks latest;
  - for a package, the highest version among its prefix's tags;
  - pre-releases are left out.

  `changelog` prints the releases' notes between two versions. `--web` opens the newest one's page.
- **What is accepted.** Only the installation answers. A release's `release.json` is compared with
  the installation's answer, never with another release's claim. The newest `ehos_app` is
  "accepted" only when the schema it writes is in `accepts.ehos_yaml`. The newest `ehosctl` is
  accepted only when its `api.speaks` lies between the installation's `oldest` and `level`. A newer
  release that is not accepted is shown as newer and not accepted, and no command to move to it is
  offered.
- **Each source can fail alone.**
  - With no installation chosen, only the releases are shown.
  - Without GitHub (offline, no token, a refusal), only the installation is shown.
  - Either way, `versions` says which source it lacks and why, and exits 0.
- **GitHub's API is read with the token the developer already gives mise**, `MISE_GITHUB_TOKEN`,
  else `GITHUB_TOKEN`, while the repositories are private.
  - It is sent only to `api.github.com` and never stored.
  - Without one, `ehosctl` says that a token is what is missing.
  - Once the repositories are public, the token is optional.
- **The notice.**
  - It is printed after a command, on stderr, at most once a day, from a cache in the user's cache
    directory.
  - It is refreshed after the command has finished, with a short timeout.
  - It never runs in CI (`CI` set), under `--json`, or when stderr is not a terminal, and it is off
    with `EHOSCTL_NO_UPDATE_NOTICE`.
  - It says one of two things: a newer `ehosctl` exists, or the installation no longer accepts this
    one.

### Consequences

- Good, because what an installation says it accepts is computed from the code that does the
  accepting. A build between releases, the local cluster included, answers correctly without
  anyone remembering to change a number.
- Good, because "newer" is never mistaken for "better". The release that would break a deployment
  is shown as such.
- Good, because the notes a developer reads are the changelog already reviewed with each change,
  and GitHub's releases become the place where they can be read.
- Good, because Stage 13's `upgrade` has what it needs: a release's image digest, and what that
  release would accept beside what the installation accepts now.
- Bad, because the API's level is raised by hand, and a route added without raising it makes a
  newer `ehosctl` look compatible with an installation that lacks it. Mitigations:
  - a test lists `/api`'s routes from the router, and fails when the list changes and the level in
    its file does not;
  - a field or a refusal code changed without the level is caught only by review, so
    `pre-pr-review`'s checklist asks.
- Bad, because a level is coarser than a version. It says a client may miss something, not what.
  `ehosctl` keeps a table of which level added each route it uses, to name what is missing. That
  table is written as each route is used, not derived.
- Bad, because a release now needs its changelog section. A tag whose section is missing or empty
  publishes nothing, which turns a release without notes into a failed release. That is intended.
- Bad, because GitHub's API costs a request per repository. Without a token it is limited to 60
  requests an hour per address, and while the repositories are private it does not answer at all.
  Mitigations: the notice's daily cache, conditional requests, and saying that a token is what is
  missing.
- Bad, because `/api/version` tells any holder of a credential the exact build an installation
  runs. Everyone who can call `/api` is already a known person or agent, so it is not shown to
  the world, unlike a public version endpoint.
- Neutral: the `ehosctl-v…` tags the plan once named are not used. `ehosctl`'s tag stays `v…`, and
  ehos-tools' other packages' releases never become latest.
- Neutral: a versioned URL (`/api/v1`) remains the way to make a promise to clients EHOS does not
  build, and is to be revisited at 1.0.

### Confirmation

- **In eh-os:**
  - A controller test shows `GET /api/version` answering a person and an agent, and refusing a
    call without a credential.
  - A test checks that `accepts` equals what `Ehos.Applications.EhosYaml` and
    `Ehos.Applications.Manifest` take, so a schema added to a check and not to the answer fails.
  - A test lists `/api`'s routes from the router and fails when they change without the API level
    and its recorded list changing with them.
  - The Mix task that writes the notes fails on a version with no section. A test shows it, and so
    does CI's run started by hand.
- **In ehos-tools**, `ehosctl`'s tests cover:
  - each case of the level comparison, level 0 included;
  - a newer release with an unaccepted schema shown as not accepted;
  - each source failing alone;
  - every condition under which the notice stays silent.
- **On the local cluster**, at the step's end (step 13's issue):
  - `ehosctl versions` prints the installation's answer beside the newest releases;
  - a binary built as an older version prints the notice once a day.

## Pros and cons of the options

### What an installation declares

#### An API level and the oldest level still served, and the schemas its checks accept

- Good, because it is right for a build between releases: the level is in the code that serves the
  routes.
- Good, because the schemas are the ones the checks take, so "accepted" is what a deployment would
  meet.
- Bad, because the level is raised by hand. A test on the router catches a new route, and only
  review catches a new field.

#### Version ranges both ways

- Good, because a version is what people already read, and no second number is needed.
- Bad, because every build of `main` calls itself the last release. The local cluster, and every
  installation upgraded by digest between releases, would be judged older than it is. Fixing that
  needs a `-dev` version after each release, and SemVer orders `0.5.0-dev` before `0.5.0`, so the
  comparison still errs.
- Bad, because a minimum `ehosctl` version names a release that may not exist yet when EHOS changes.

#### A versioned URL

- Good, because it is the standard way a public API promises compatibility, and a client of `/v1`
  is never surprised.
- Bad, because every route, test, document and `ehosctl` call moves now. Before 1.0 the API grows
  every stage, so a new prefix per break would leave EHOS serving several copies of the same
  routes. A level gives `ehosctl` the same answer without that.

#### Nothing

- Good, because there is nothing to build or keep.
- Bad, because `ehosctl` can only say something is wrong after a command fails, cannot tell "too
  old" from "too new", and cannot warn a developer before they generate or deploy.

### What a release publishes

#### Its changelog section and `release.json`

- Good, because the notes are the reviewed changelog, and the declared facts are computed by CI
  from the code that is released.
- Bad, because each repository needs a Mix task and a release job. The ehos-tools job exists, and
  the eh-os and eh-os-contract jobs are new.

#### GitHub's generated notes

- Good, because there is nothing to build.
- Bad, because a list of pull request titles is not what a developer upgrading needs, and nothing
  machine-readable comes with it.

#### The changelog section alone

- Good, because there is one artefact.
- Bad, because prose is not a contract. Reading "writes `ehos.yaml/v3`" out of a sentence would
  break the first time the sentence is reworded.

#### A compatibility table

- Good, because everything is in one place a person can read.
- Bad, because it is written by hand away from the code it describes, and drifts. The same drift
  eh-os-contract's changelog rule warns of.

### How `ehosctl` decides

#### The installation says what is accepted; GitHub's releases say what exists and what changed

- Good, because each source answers only what it knows. The installation knows what it accepts, and
  the releases know what exists.
- Good, because either source can fail and the other's answer is still shown.
- Bad, because it is two requests, one of them to GitHub with a token.

#### GitHub's releases alone

- Good, because one source, and no route to build.
- Bad, because an installation running a build between releases has no release to look up, which
  is the local cluster and any installation upgraded by digest.

#### The installation alone

- Good, because `ehosctl` would need no GitHub token.
- Bad, because the governance plane would call GitHub from the cluster, with a token in the
  cluster, which is a new path out (driver 5).
- Bad, because a newer `ehosctl` is news without any installation, and `init` runs without one.

## More information

Decided under [#358](https://github.com/EmpoweredHouse/eh-os/issues/358), Stage 7's step 13. It
builds on:

- D-78, the image index published per commit;
- D-79, installing by digest;
- D-87, `ehosctl`'s governed plane;
- T-02, moving `ehos_app` by running its installer again;
- T-05, `eh_os_contract` followed by `main`.

Revisit:

- at 1.0, when the API makes promises to clients EHOS does not build, where a versioned URL may
  replace the level;
- when eh-os-contract tags again and T-05 is superseded, when `eh_os_contract` is reported as a
  release instead of a commit;
- when the repositories are public, when the token becomes optional.
