---
status: accepted
date: 2026-10-26
decision-makers: [Emil]
consulted: []
---

# D-146 · A build is a record of its own, registered by CI with the commit it came from; a deployment names a build, and a promotion's review links to what changed

*Amended on 28 October 2026 ([#1033](https://github.com/EmpoweredHouse/eh-os/issues/1033)):* the 60
registrations a minute on each node are counted per application and ref, the ref GitHub's token
named, and a person's per application and person, rather than per application alone, with at
most 240 a minute of the application, so runs on many refs do not multiply it without end. A pull
request's workflow, which any ref a trust accepts can run, then spends its own ref's
registrations and the application's 240, not `main`'s 60; runs on four refs at once at their
bound would still spend the application's; a `pull_request_target` workflow runs on its base's ref, and
spends that ref's. Counting only well-formed registrations would still let one ref
fill the bucket with valid ones, and keeping the rule left `main` blockable from any accepted ref.
The choice was the user's, who left it to the assistant.

*Amended on 29 October 2026 ([#1015](https://github.com/EmpoweredHouse/eh-os/issues/1015)):* a
promotion keeps, when it is asked for, production's deployment in force
([D-65](0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md)), the newest pending,
starting or active, whatever its version, rather than the newest active. A promotion approved just
before has put its version in force while its deployment is still pending or starting, and the
deployment it replaces is still active: keeping that one compared the candidate with the version
before. A version put in force by an activation alone runs as the deployment it had. When the
deployment kept failed or was withdrawn, it never ran: while the promotion waits and production has
not moved, its review compares with the one active now, and once it is decided says
`in_force_unknown`. Keeping only the newest deployment of the version in force was tried first and
left out a pending one and a version put in force by an activation. The user agreed on 29 October
2026.

## Context and problem statement

The console names a version of an application by its image digest, `sha256:f29668981d13`, and since
[D-129](0129-a-deployment-shows-beside-its-digest-the-github-run-its-credential-was-exchanged-for-or-what-its-deployer-states.md)
shows beside it where its deployment came from: the GitHub run whose token a pipeline exchanged, or
what a person states with `ehosctl deploy --commit --ref`. On 26 October 2026 the installation
administrator, reading an application's candidates and promotions, still could not say what a candidate
was: its deployment had been made by a person, without `--commit`, so it showed the digest alone.
Even where a commit is shown, the console gives no link to it, no title, author or date, and nothing
of what a promotion would change in production.

The cause is that EHOS knows a version only from the moment it is deployed. The template's pipeline
(`ehos_app`'s `ci.yml`, in
[ehos-tools](https://github.com/EmpoweredHouse/ehos-tools/blob/main/packages/ehos_app/priv/templates/ehos_app.install/ci.yml.eex))
builds and publishes an image on every push to `main` and on every pull request of the repository,
but deploys only a pull request's, to that pull request's own ephemeral environment
([D-121](0121-a-pipeline-credential-exchanged-for-a-pull-request-reaches-only-that-pull-request-s-ephemeral-environment.md)).
What `main` builds sits in `ghcr.io` and in a GitHub artifact, `ehos-deployment`, unknown to EHOS.
When several pull requests are merged and someone wants the result in an ephemeral environment to
try, they copy a digest and a manifest out of that artifact into `ehosctl deploy`, and EHOS learns
where it came from only if they say so.

Three further gaps come from the same place:

- **The image and its manifest are two loose files.** They come from one commit, in two jobs of one
  run (`check` writes the manifest with `ehosctl verify`, `publish` the image's index), and only the
  artifact keeps them together. `ehosctl deploy` takes any image with any manifest; nothing in EHOS
  can tell that a candidate's manifest is the one its image was built with.
- **The deployment's files come from several commands.** `mix eh_os_contract.manifest` (in
  `eh_os_contract_auth`) writes the manifest, `mix eh_os_contract.graph` (in `eh_os_contract`) the
  graph documents
  ([D-123](0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md),
  [D-134](0134-a-deployment-also-carries-its-contracts-and-process-modules-graph-documents-and-the-console-opens-an-application-s-domain-from-the-landscape-drawn-from-that-deployment.md)),
  and the workflow, `ehosctl verify` and every person who deploys by hand put them together each
  their own way.
- **D-129 names the run that deployed, not what was built.** It says so in its consequences, and
  leaves a build provenance attestation open as the way to close it.

A process owner approving a promotion
([D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md))
approves a change to production. Today they are shown a digest.

## Decision drivers

- What is approved, pinned and compared stays the digest and the authority it carries (D-105,
  D-129): nothing in this record is what a decision binds to.
- Who vouches for each name stays unmistakable: what GitHub signed, what a run or a person says, and
  what EHOS observed itself are told apart by a label the console writes, never by the text.
- No new path from the governance plane to the outside (D-129's driver): EHOS reaches no registry
  and no GitHub API.
- Every version the template's pipeline builds is named without anyone doing anything, `main`'s
  included, so that "merge several pull requests, then try the result" needs no copying.
- One set of files is a deployment, made by one command, so the image, the manifest and the graph
  documents a candidate runs are known to be one commit's.

## Considered options

1. **As today**: D-129's names, deploying an image and a manifest as two files.
2. **EHOS reads what it lacks from outside**: the image's OCI annotations and creation time from the
   registry, and a commit's title, author, date and history from GitHub's API, by the commit D-129
   holds.
3. **A build is a record of its own.** CI registers each build it publishes, as the bundle one
   command writes beside the image's digest, under its pipeline's credential, so GitHub's token names
   the run and the commit; a deployment names a build; the console shows a build's commit with a
   link, its title, author and date, and a promotion's review links to what changed since
   production.
4. **A verified build provenance attestation** (SLSA, as `actions/attest-build-provenance` signs it)
   binding the image's digest to the commit it was built from, checked by EHOS at deployment.

## Decision outcome

Chosen option: **3**, because it gives every version CI builds a name a person reads, from a token
EHOS already verifies, before anyone deploys it; makes a deployment one commit's files instead of two
loose ones; and needs no new path out. Option 4 is the stronger binding; it fits on top of option 3,
as an attestation a build carries, and stays open on D-129's terms.

### A build

A **build** belongs to one application. It holds:

- **the bundle**: the image, by the digest of its index; the manifest, as its bytes, digested as a
  deployment's is (D-52); and the graph documents, within D-123's bounds (at most 512, 32 MiB in
  all), kept once per application as D-123 keeps a deployment's;
- **from GitHub's token**, when a pipeline registered it: the repository, by its id and its name,
  ref, commit, event, workflow (`job_workflow_ref`), `run_id` and `run_attempt`, taken from the
  exchange that issued the credential, as D-129 takes a deployment's, the repository's id and the
  workflow added. For a pull request the commit is GitHub's test merge, as in D-129;
- **stated by the run**, or by the person who registered it: the commit's title (its first line),
  author name and commit time, an RFC 3339 time in UTC no later than its registration; for a pull request, its number, head commit and title; and the commits
  before it, at most 100, each its full commit and title, newest first, following first parents, so
  that on a branch merged by pull requests each is one pull request. Every field has a bounded form,
  and the server checks the form, never the truth: a commit, a ref and a number as D-129's stated
  commit and ref are, in ASCII; a title and an author's name, which are rightly not ASCII ("Müller"),
  in Unicode normalised to NFC, at most 256 characters, as GitHub bounds a pull request's title,
  with no control character (Unicode's `Cc`) and no bidirectional control (U+202A to U+202E, U+2066
  to U+2069), so that one cannot be made to read as another or as a label; a joiner, which an emoji
  or a Persian name rightly holds, is taken. `ehosctl` strips what the server refuses and shortens
  what is longer, on a character's boundary, before it sends a stated field, so a commit's title
  never fails a pipeline; another client is refused;
- **observed by EHOS**: when it was registered, and by which principal.

A build is registered once per run attempt, by repository: the same run attempt of the same
repository registering again gets the build it registered, whoever wins a race to register it, and a
different bundle from it, by the digests of the image and of `bundle.json`, is refused. The same bundle from two runs is two builds,
as one digest deployed twice is two deployments with two names (D-129).

**Who registers.** A pipeline's credential, from any ref its trust accepts
([D-110](0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md)),
on one route more than D-110 lists, `POST /api/v1/applications/:name/builds`, and on no route that
reads builds: registering deploys nothing and reaches no environment, so D-121's limit on a pull request's
credential is unchanged. A trust that accepts a branch, such as `main`, gives that branch's runs
D-110's reach as well (below, under Consequences). A person holding `ehos.application.deploy` on the application, with
`ehosctl builds register`; their build has no token's fields and shows as stated by them. Each
registration, and each refused, is in the audit record as `build.register`. Registering takes
`ehos.application.deploy` on the application, the clause by which a pipeline's credential already
makes an environment, which reaches no environment and so has no D-121 pin. At most 60
registrations a minute are taken per application and ref on each node of the governance plane (as
amended above); past them the
answer is 429 and the refusals are counted, not each recorded, as D-110's exchange counts.

**How long a build is kept.** A build that a deployment names is kept for good, as that deployment's
row and files are, whatever became of the deployment since. One that none names is removed 30 days
after it was registered, the time a merged change is tried in, and sooner when one ref holds more
than 50 such builds, the oldest of that ref first, so pushes to one ref, a pull request's, never
remove another ref's builds and the newest of every ref stays; its bundle's graph documents go with it, unless another
build or a deployment keeps them. Removing a build and deploying it are decided under one lock on the
build, so a deployment never names a build being removed.

### A deployment names a build

`POST /api/v1/deployments` takes `build` in place of the image, manifest and graph documents: a
build's id, which must be a build of the application deployed and is otherwise not found; a commit;
or `latest` with a `ref`. EHOS resolves a commit or `latest` within one repository, which the
request names when the application trusts more than one, to the build whose commit or ref GitHub's
token named with the highest run and attempt, never one a person or a run stated: a build stated by a
person is deployed by its id alone, so a stated ref cannot pass for CI's `latest`, and an old run run
again does not pass a newer run. `ehosctl deploy <app> --env E --build <id | commit>` and `--build
latest --ref <ref>`, each with `--repository` where it is needed, send them. EHOS assumes no branch: a
trust accepts whatever refs its administrator names (D-110), a team's flow may build `main`,
`develop`, `release/*` or tags, and EHOS, which asks GitHub nothing, does not know a repository's
default branch. So builds are kept and listed by ref, and "latest" always names one; `main` is only
the template's default, in its workflow and its instructions. The deployment is decided exactly as
one made from the same files (`Ehos.Deployments`), keeps the build it was made from, and its name is
the build's.

Deploying an image and a manifest as files stays, for an application built outside CI and for every
client made before this; such a deployment keeps D-129's name or none, and the console shows it as
not from a build.

The template's `preview` job deploys the build its own run registered, by id, so a pull request's
candidate is one commit's bundle by construction.

Whether a production environment accepts only a candidate made from a build is not decided here: it
is a rule about what may reach production, and needs its own record once builds exist.

### What the console shows

- **An application's builds**, newest first, by ref: commit title, author, commit time, when
  registered, the ref or pull request, and links to the commit and the run on GitHub, built from the
  repository and the commit GitHub's token named, never from a stated field. Beside each, for someone
  holding `ehos.application.deploy`, "Deploy to an ephemeral environment", which asks which.
- **Wherever a version is listed** (candidates, promotions, a promotion's review, "In force",
  "Before"), a deployment from a build shows the build's commit title, author, time and links, under
  D-129's two labels, with "stated by the run" for the run's fields; the digest stays beside it.
- **A promotion's review** shows what it changes in production. A version in force is a manifest
  version, which deployments of several images share, so a promotion keeps, when it is asked for,
  the deployment active in production then (production's deployment in force, as amended above),
  and the review compares with that one; while none is kept, with the one active now. When the candidate's build and that deployment both name a commit
  of the same repository from GitHub's token, a link to GitHub's
  comparison of the two (`/compare/<in force>...<candidate>`); and, when the version in force's commit
  is among the commits the candidate's build stated, those between the two, titled, as stated by the
  run. The link is what a reader checks the list against, and no stated commit is ever a link.
  Otherwise, the review says what is missing to compare. Both are part of production's side of the
  review, shown only to whoever production's side is shown to today, and a decided promotion
  compares with the deployment it kept, never the candidate with itself.
  Production made from a pull request's candidate has a test-merge commit that no branch's history
  holds, so the list appears once production came from a branch's build; the link appears either
  way.

The API gives the same: a build's `source` as D-129's `github_run` or `stated`, its `stated` fields
apart from the token's, and a promotion's `compare` link and `changes`.

### What changes in eh-os-contract and ehos-tools

- **eh-os-contract**: one command, `mix eh_os_contract.bundle --output-dir <dir>`, in
  `eh_os_contract_auth`, which holds `eh_os_contract.manifest` today, writes the whole bundle a
  deployment takes: the manifest, the graph documents, and `bundle.json`, an index naming each file
  with its SHA-256 and the bundle's format version. Its format is EHOS's API, so the form of
  `bundle.json` is held here and in the schema EHOS publishes; the command is eh-os-contract's.
  `eh_os_contract.manifest` and `eh_os_contract.graph` stay for a while, each one part of the bundle,
  and their documentation says so.
- **ehosctl**: `ehosctl builds register <dir> --image <ref@digest>` and `ehosctl builds list <app>`;
  `ehosctl deploy --build`; `ehosctl deploy --bundle <dir>`, which reads the bundle in place of
  `--manifest` and `--graph`; `ehosctl verify` writes the bundle with the new command. In a GitHub
  Actions job `builds register` also sends what it reads from the checkout: the commit's title,
  author and time, a pull request's number, head and title, and the commits before it. Each route's
  row goes in [docs/ehosctl.md](../ehosctl.md) with it.
- **ehos_app's template**: `check` writes the bundle; `publish`, on a push to `main` and on a pull
  request, registers the build after the index is pushed, which needs `id-token: write` and the trust
  to accept `refs/heads/main` as well as `refs/pull/*/merge`; `preview` deploys that build. A
  repository whose trust accepts only pull requests keeps today's behaviour on `main`, and `publish`
  says how to add the ref. A team with another flow changes the workflow's `push` branches and the
  trust's refs alike; nothing else names `main`. The checkout needs enough history for the 100
  commits (`fetch-depth: 101`).

Whether these need ehos-tools' own records (`T-xx`), for the template's new step and for what
`ehosctl` reads from a checkout, is ehos-tools' to decide.

### Consequences

- Good, because every build CI publishes, `main`'s included, is named by its commit, title, author
  and time before anyone deploys it, and trying the result of several merged pull requests is
  choosing a build.
- Good, because a candidate made from a build runs one commit's image, manifest and graph documents,
  registered together by one run, rather than two files someone paired.
- Good, because a process owner sees what a promotion changes, and can check the list on GitHub.
- Good, because the governance plane still reaches nothing outside: every link is built from what
  the token named.
- Bad, because the binding between the image and the commit is no stronger than D-129's: the run that
  registers a build says what it built, and a workflow on an accepted ref can register any digest.
  It is closer than D-129's name, since the run that registers is the one that built and pushed the
  image in the template, but it is not proof. Option 4 closes it, and fits on a build as an
  attestation it carries.
- Bad, because the title, author, time and commit list are what the run read from its checkout, and
  a git author and commit time are what whoever made the commit wrote. They are shown as stated by
  the run, under the link that checks them.
- Bad, because a pipeline on `main` now needs a trust that accepts `refs/heads/main`, and under
  D-110 a branch's credential does more than register: it reaches every ephemeral environment of
  the application, not one pull request's (D-121). The administrator who sets trusts decides that
  per application; the template's instructions ask for the trust to require a protected ref, so only
  what a ruleset lets onto `main` runs with it, and the console's warning on a trust that accepts a
  branch without one (D-110) stays. A credential that may only register, from a ref a trust accepts
  for that alone, would narrow it further; it is left for when builds exist.
- Bad, because builds take room: a bundle per push and per pull request's push, graph documents
  included. Graph documents are kept once per application (D-123), and an unused build goes after
  30 days.
- Bad, because there are now two ways to deploy, from a build and from files, for as long as files
  are accepted, and two commands to make a bundle for a while.
- Neutral: a pull request's build's commit is GitHub's test merge, which goes when the pull request is
  merged, so its links may stop resolving; its number and stated head commit stay, as D-129 shows
  them.
- Neutral: a deployment made before this, or from files, shows as today.

### Confirmation

Tests to write when it is built; none exists yet:

- A build registered with a pipeline's credential carries its exchange's repository, ref, commit,
  event, workflow, run and attempt, never a commit sent in the request in their place; a person's
  carries none of them and is `stated`.
- The same run attempt registering twice, at once included, gets one build, and a second, different
  bundle from it is refused; one bundle from two runs is two builds.
- A pipeline's credential is admitted on `POST /api/v1/applications/:name/builds` and still refused
  on every other route D-110 does not list; registrations past 60 a minute are refused and counted.
- A pull request's credential registers a build and still deploys only to its own environment
  (D-121's tests, unchanged).
- A deployment by `build` is decided as one from the same image, manifest and graph documents, and is
  refused where that one would be; it keeps its build. Another application's build id is not found.
  A commit or `latest` resolves only to a build whose commit or ref GitHub's token named.
- A stated field outside its form is refused: a non-ASCII commit or ref, a title or name with a
  control character or a bidirectional control, a title past 256 characters, a commit time after
  its registration; a title or name in another script, or with a joiner, is taken, and `ehosctl`
  sends a too-long or controlled title shortened and stripped rather than failing. A
  stated field is shown only under "stated by", and no link is made from one.
- A promotion's review gives the comparison link only when both commits come from GitHub's token for
  the same repository, and the list only when the version in force's commit is among the build's
  stated commits; both only to whoever sees production's side of the review, and a decided
  promotion compares with the deployment active in production when it was asked for (in force, as
  amended above).
- An unused build is removed after 30 days, or as the 51st unused one of its ref, and a used one is
  not; a pull request's pushes remove no other ref's builds; a commit or `latest` resolves within
  one repository, to the highest run and attempt; a deployment of a build being removed either keeps it or is refused.
- D-105's tests, unchanged: approving, pinning and the collision check read no build.
- In ehos-tools, the template's workflow test holds that `publish` registers the build and `preview`
  deploys it by id; in eh-os-contract, that `eh_os_contract.bundle` writes the files the bundle's
  schema names, each with its digest.

## Pros and cons of the options

### 1 · As today

- Good, because nothing changes.
- Bad, because what `main` builds is unknown to EHOS until someone deploys it, and a candidate deployed
  by hand shows the digest alone unless its deployer states a commit.
- Bad, because a candidate's image and manifest are paired by whoever deployed them.

### 2 · EHOS reads what it lacks from outside

- Good, because nothing in the pipeline changes, and the commit's title, author and date come from
  GitHub, not from the run.
- Bad, because the governance plane would reach the registry with credentials for a private one such
  as `ghcr.io`, and GitHub's API with a token of its own, which D-129 declined as a new path out.
- Bad, because it still knows a version only once deployed, and still pairs nothing: it names what was
  deployed, and leaves "merge, then try" as copying a digest.
- Bad, because an image's annotations are what whoever built it wrote, as unchecked as option 3's
  stated fields.

### 3 · A build is a record of its own

- Good, because it names every build before it is deployed, from the token EHOS already verifies.
- Good, because a deployment becomes one commit's bundle, and making one is one command.
- Good, because it reaches nothing outside.
- Bad, because the run says what it built, and the commit's details are stated by it (above).
- Bad, because it changes three repositories, and needs trusts on `main`.

### 4 · A verified build provenance attestation

- Good, because it binds the image's digest to the commit it was built from, the strongest claim on
  offer.
- Bad, because EHOS would verify Sigstore bundles and their certificate chain, for which D-129 found
  no package on hex.pm on 20 October 2026, and would fetch the attestation from the registry or from
  GitHub unless the run sends it.
- Bad, because it names the commit, not its title, author or what changed, nor pairs the manifest; it
  answers less of the problem than option 3 does, and the stronger part of it fits on a build.

## More information

No issue yet: proposed from a conversation with the installation administrator on 26 October 2026,
about an application's candidates. A plan to build it opens the issues, one per repository's part.

Accepted by Emil on 26 October 2026, after
[#1008](https://github.com/EmpoweredHouse/eh-os/pull/1008) proposed it. It amends D-110 by one route a pipeline's credential is admitted on, to register a build, and
D-129: a deployment's name comes from its build when it has one, and
from D-129's sources otherwise. It changes what the architecture names (a build, between a pipeline
and a deployment, in [Operation](../architecture/operation.md)); the pull request that builds it
updates `docs/architecture/` with it.

Revisit when a maintained library lets EHOS verify a build provenance attestation (option 4, on a
build), and when deciding whether production accepts only candidates made from a build.
