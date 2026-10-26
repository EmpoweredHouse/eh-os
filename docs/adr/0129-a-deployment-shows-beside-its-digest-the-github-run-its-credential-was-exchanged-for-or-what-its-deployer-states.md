---
status: accepted
date: 2026-10-20
decision-makers: [Emil]
consulted: []
---

# D-129 · A deployment shows, beside its digest, the GitHub run its credential was exchanged for, or what its deployer states

*Amended by [D-146](0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md) (26 October 2026):* a deployment made from a build takes its name from the
build, which CI registers with the commit GitHub's token names; D-129's sources name a deployment
made from files.

## Context and problem statement

The console names every version of an application's code by its image digest,
`sha256:489fe61d400f`. On 20 October 2026 the installation administrator, reading taxvision's
page, could not tell from the digests which candidate was which, which change a promotion would put
in production, or what an earlier deployment in "Before" had been. A digest is the right identity:
what a process owner approves and what production pins is the digest, with the authority it puts in
force
([D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)),
and nothing else names exactly those bytes. It is not a name a person reads. Step 4 of the
[console clarity plan](../plans/console-clarity.md) shows a version by where it came from; the
question is where that name comes from, who vouches for it, and what EHOS trusts it for.

Three sources exist. A pipeline deploys as its application's deployment identity after exchanging
GitHub Actions' token
([D-110](0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md),
amended by
[D-114](0114-a-disabled-person-is-not-permitted-a-pipeline-is-refused-at-the-plug-as-deployment-identity-and-names-its-environments-after-its-application.md)
and
[D-121](0121-a-pipeline-credential-exchanged-for-a-pull-request-reaches-only-that-pull-request-s-ephemeral-environment.md)).
GitHub signs that token, and it names the repository, the ref, the commit (`sha`), the run
(`run_id`, `run_attempt`) and the event; `Ehos.DeploymentIdentities.Exchange` verifies and records
them, with the issued credential's `jti`. An image may carry OCI annotations
(`org.opencontainers.image.revision`, `…version`) written by whoever built it. A person deploying
with `ehosctl` may say which commit they deploy.

What the template's pipeline does matters, since most applications use it. Its workflow builds the
image in one job, publishes it in another and deploys a preview in a third, `preview`, all in one
workflow run, on `pull_request`; its trust is for `refs/pull/*/merge`. For that event GitHub's
token names the pull request's merge ref, `refs/pull/<n>/merge`, and its test-merge commit, not the
pull request's head commit. Only an ephemeral environment is reached with a pipeline's credential
(D-110), and an ephemeral environment's deployment is exactly what a process owner promotes
(D-105).

## Decision drivers

- What is approved, pinned and compared stays the digest and the authority it carries: a name is
  never what a decision binds to.
- The name is read by a person who approves: a misleading one is a way to production. Who vouches
  for a name must be unmistakable, and a stated name must not be able to pass for a checked one.
- No new path from the governance plane to the outside: it reaches no registry today. It only
  parses an image's reference (`Ehos.Cluster`); the workloads' pods pull images, with the pull
  credential the chart gives the operator (`Ehos.Operator.Environment`).
- A candidate made by the template's pipeline gets a name without anyone doing anything.

## Considered options

1. The digest only, as today.
2. The deployer states the source with the deployment, a pipeline as a person does, and EHOS shows
   it as stated.
3. EHOS reads the image's OCI annotations from the registry, by digest, when it is deployed.
4. A deployment made with a pipeline's credential shows the GitHub run whose exchange issued that
   credential, as GitHub's token named it; a person's deployment shows what they state, as theirs;
   the digest stays the identity.
5. EHOS verifies a build provenance attestation (SLSA, as GitHub's artifact attestations sign it)
   that binds the digest to the commit it was built from.

## Decision outcome

Chosen option: **4**, because it names every candidate a pipeline deploys, which is what a process
owner approves, from a token EHOS verifies already, with no path to the outside, and keeps a
person's statement apart from it. Option 5 is the stronger binding and stays open.

**What is kept.**

- A deployment made with a pipeline's credential keeps, from the exchange that issued that
  credential (found by the credential's `jti`, which the exchange records), its repository, ref,
  commit, event, `run_id` and `run_attempt`. Nothing the pipeline sends in its request is taken
  instead. The credential's format does not change.
- A deployment a person makes may state a commit, 40 or 64 hexadecimal characters, and a ref that
  follows git's rules for a ref name, in printable ASCII only, at most 255 bytes; anything else is
  refused, so a stated name cannot borrow a Unicode space or a look-alike letter to read as the
  other kind. The server checks the form, never the truth. `ehosctl deploy` sends them only when
  the person gives them (`--commit`, `--ref`): a checkout's commit has no tie to the image deployed,
  so it is never sent for them.
- A name belongs to a deployment, not to a digest: the same digest deployed twice may show two
  names. A promotion keeps its own candidate deployment's name, so production shows where that
  candidate came from.

**What is shown.** Beside the digest, wherever a version of the code is listed (candidates,
promotions and their review, "In force", "Before"), in two kinds told apart by a fixed label the
console writes, never by the text that follows it. The API gives the same as a `source` object
whose `kind`, `github_run` or `stated`, the server sets, beside the fields of that kind, so
`ehosctl` and any other client tell them apart by the field, not by the text:

- *From GitHub's token*: the repository; for a pull request, "pull request #42" and its test-merge
  commit, said to be that; for a branch or tag, its name, as it was at the run; the full commit,
  shortened only where the whole is a click away; and the run, linked from the repository and the
  numeric `run_id` alone, with its attempt.
- *Stated by `ada@example.com`*: the commit and ref as given, never linked as if checked.

Without either, the digest alone, as today. Nothing is decided on the name: approving, pinning and
the collision check compare what they compare today, never the name.

### Consequences

- Good, because every candidate the template's pipeline deploys is named by its pull request and
  run, from a token GitHub signed and EHOS verifies already, without a change to the pipeline.
- Good, because the governance plane reaches nothing new.
- Good, because a reader sees who vouches for a name, from a label nothing a deployer sends can
  write.
- Bad, because the name says which run deployed the image, not what the image was built from. A
  workflow on an accepted ref can deploy any digest: an older image, one from elsewhere, one built
  outside CI. Whoever may change the workflow on such a ref can, which for a pull request is anyone
  who can push to it and whose GitHub account is linked to a person permitted to deploy the
  application (D-110); D-121 limits what that run reaches to its own preview, and that preview is
  a candidate a process owner may promote. The console says "deployed by run …", never "built from".
  Option 5 is what would close it.
- Bad, because a pull request's commit in the token is GitHub's test merge, not the head its author
  knows, and it goes when the pull request is merged; the name shows the pull request's number
  first for that reason.
- Bad, because the credential is a bearer token for up to ten minutes: whoever holds it deploys
  under that run's name. The name says which run's exchange issued the credential used, not that
  the run made the call.
- Bad, because a person's statement can be wrong or false, and an API caller other than `ehosctl`
  states what it likes; it is shown as theirs and decides nothing.
- Neutral: a deployment made before this is built keeps no name.

### Confirmation

- A test that a deployment made with a pipeline's credential carries its exchange's repository,
  ref, commit, event, run and attempt, and that a commit sent in that request is not taken instead;
  and that a credential from one exchange never carries another's.
- A test that a stated commit and ref are refused outside their form, a non-ASCII character
  included, and are shown under the "stated by" label only; and that the API's `source.kind` is
  `stated` for them and `github_run` only for a deployment with a pipeline's credential.
- A test that one digest deployed with two names shows each with its deployment, and that a
  promotion keeps its candidate's.
- D-105's tests, unchanged: approving, pinning and the collision check do not read the name.

## Pros and cons of the options

### 1 · The digest only

- Good, because nothing changes and nothing can be misread.
- Bad, because no one can tell candidates, promotions or earlier deployments apart without looking
  a digest up elsewhere.

### 2 · The deployer states the source, a pipeline as a person does

- Good, because it is small, and works for a person and a pipeline alike, in every environment.
- Bad, because a pipeline's statement would be as unchecked as a person's, though EHOS holds a
  signed token for the same run; a process owner would read a candidate's name with nothing behind
  it.

### 3 · OCI annotations read from the registry

- Good, because the name travels with the image, whoever deploys it.
- Bad, because the governance plane would reach the registry, with credentials for private ones
  such as `ghcr.io`, which it does not today.
- Bad, because an annotation is what whoever built the image wrote: no more checked than option 2.

### 4 · The run from GitHub's token, or a person's statement

- Good, because every pipeline candidate is named from a token GitHub signed and EHOS verifies.
- Good, because the two kinds are kept and shown apart.
- Bad, because it names the run that deployed, not the build (above), and covers only what a
  pipeline deploys, which is ephemeral environments; elsewhere a deployment has a stated name or
  none.

### 5 · A verified build provenance attestation

- Good, because it binds the digest to the commit it was built from, the strongest claim on offer.
- Bad, because EHOS would verify Sigstore bundles and their certificate chain, for which hex.pm
  lists no package (searched on 20 October 2026), and fetch attestations from the registry or
  GitHub, a new path out.
- Bad, because every application's pipeline would have to produce one.

## More information

Decided under [#772](https://github.com/EmpoweredHouse/eh-os/issues/772) (Console clarity,
step 4).

Revisit when a maintained library lets EHOS verify a build provenance attestation, or when a
pipeline deploys outside ephemeral environments: then option 5 can name a deployment by what it was
built from.
